package main

// DoH, DoH3, DoT et DoQ. Chaque serveur garde ses propres connexions, remplaçables sans perdre de requête.

import (
	"bytes"
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"slices"
	"strconv"
	"sync"
	"time"

	"codeberg.org/miekg/dns"
	"github.com/quic-go/quic-go"
	"github.com/quic-go/quic-go/http3"
)

var floRootCAs *x509.CertPool // nil : autorités du système

// Une connexion remplacée reste ouverte le temps que ses requêtes en cours se terminent.
const floGrace = 10 * time.Second

var floSessions = tls.NewLRUClientSessionCache(16)

// tls ajoute les choix propres au serveur.
func (s *floServer) tls(host string, protos ...string) *tls.Config {
	config := floTLS(host, protos...)
	if s.TLS13 {
		config.MinVersion = tls.VersionTLS13
	}
	return config
}

func floTLS(host string, protos ...string) *tls.Config {
	return &tls.Config{ServerName: host, NextProtos: protos, MinVersion: tls.VersionTLS12, RootCAs: floRootCAs, ClientSessionCache: floSessions}
}

func (s *floServer) port(fallback int) int {
	if s.Port > 0 {
		return s.Port
	}
	return fallback
}

// addresses rend les adresses du serveur, sans DNS si elles sont fournies, selon son choix IPv4 ou IPv6.
func (s *floServer) addresses(ctx context.Context, host string, port int) ([]string, error) {
	ips := s.IPs
	if len(ips) == 0 {
		found, err := net.DefaultResolver.LookupHost(ctx, host)
		if err != nil {
			return nil, err
		}
		ips = found
	}
	var v4, v6, out []string
	for _, ip := range ips {
		parsed := ParseIP(ip)
		if parsed == nil {
			continue
		}
		addr := net.JoinHostPort(parsed.String(), strconv.Itoa(port))
		out = append(out, addr)
		if parsed.To4() != nil {
			v4 = append(v4, addr)
		} else {
			v6 = append(v6, addr)
		}
	}
	switch s.IPMode {
	case "v4":
		out = v4
	case "v6":
		out = v6
	case "v4first":
		out = append(v4, v6...)
	case "v6first":
		out = append(v6, v4...)
	}
	if len(out) == 0 {
		if family := map[string]string{"v4": "IPv4", "v6": "IPv6"}[s.IPMode]; family != "" {
			return nil, errors.New("aucune adresse " + family + " pour " + host)
		}
		return nil, errors.New("aucune adresse pour " + host)
	}
	return out, nil
}

// floDial essaie les adresses en parallèle, avec 300 ms d'écart.
func floDial[T any](ctx context.Context, addrs []string, dial func(context.Context, string) (T, error), drop func(T)) (T, error) {
	type result struct {
		conn T
		err  error
	}
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	results := make(chan result, len(addrs))
	for i, addr := range addrs {
		go func() {
			select {
			case <-ctx.Done():
				results <- result{err: ctx.Err()}
				return
			case <-time.After(time.Duration(i) * 300 * time.Millisecond):
			}
			conn, err := dial(ctx, addr)
			results <- result{conn, err}
		}()
	}
	var firstErr error
	for i := range addrs {
		r := <-results
		if r.err == nil {
			go func(left int) {
				for range left {
					if late := <-results; late.err == nil {
						drop(late.conn)
					}
				}
			}(len(addrs) - i - 1)
			return r.conn, nil
		}
		if firstErr == nil || errors.Is(firstErr, context.Canceled) {
			firstErr = r.err
		}
	}
	var zero T
	return zero, firstErr
}

func floPrefixed(query []byte) []byte {
	out := make([]byte, 2+len(query))
	binary.BigEndian.PutUint16(out, uint16(len(query)))
	copy(out[2:], query)
	return out
}

func floReadPrefixed(r io.Reader) ([]byte, error) {
	var size [2]byte
	if _, err := io.ReadFull(r, size[:]); err != nil {
		return nil, err
	}
	out := make([]byte, binary.BigEndian.Uint16(size[:]))
	_, err := io.ReadFull(r, out)
	return out, err
}

// --- DoT

type floDoT struct {
	server *floServer
	mu     sync.Mutex
	idle   []floIdle
}

type floIdle struct {
	conn *tls.Conn
	at   time.Time
}

func (d *floDoT) take() *tls.Conn {
	d.mu.Lock()
	defer d.mu.Unlock()
	for len(d.idle) > 0 {
		last := d.idle[len(d.idle)-1]
		d.idle = d.idle[:len(d.idle)-1]
		if time.Since(last.at) < 10*time.Second {
			return last.conn
		}
		last.conn.Close()
	}
	return nil
}

func (d *floDoT) reset() {
	d.mu.Lock()
	idle := d.idle
	d.idle = nil
	d.mu.Unlock()
	for _, i := range idle {
		i.conn.Close()
	}
}

func (d *floDoT) dial(ctx context.Context) (*tls.Conn, error) {
	addrs, err := d.server.addresses(ctx, d.server.Host, d.server.port(853))
	if err != nil {
		return nil, err
	}
	dialer := tls.Dialer{Config: d.server.tls(d.server.Host, "dot")}
	return floDial(ctx, addrs, func(ctx context.Context, addr string) (*tls.Conn, error) {
		conn, err := dialer.DialContext(ctx, "tcp", addr)
		if err != nil {
			return nil, err
		}
		return conn.(*tls.Conn), nil
	}, func(c *tls.Conn) { c.Close() })
}

func (d *floDoT) exchange(query []byte, timeout time.Duration) ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	for {
		conn := d.take()
		reused := conn != nil
		if !reused {
			var err error
			if conn, err = d.dial(ctx); err != nil {
				return nil, err
			}
		}
		deadline, _ := ctx.Deadline()
		_ = conn.SetDeadline(deadline)
		_, err := conn.Write(floPrefixed(query))
		var response []byte
		if err == nil {
			response, err = floReadPrefixed(conn)
		}
		if err == nil {
			d.mu.Lock()
			d.idle = append(d.idle, floIdle{conn, time.Now()})
			d.mu.Unlock()
			return response, nil
		}
		conn.Close()
		if !reused || ctx.Err() != nil {
			return nil, err
		}
	}
}

// --- DoQ

type floDoQ struct {
	server *floServer
	mu     sync.Mutex
	conn   *quic.Conn
}

func floQUIC() *quic.Config {
	return &quic.Config{MaxIdleTimeout: 30 * time.Second, HandshakeIdleTimeout: 5 * time.Second}
}

func (d *floDoQ) get(ctx context.Context) (conn *quic.Conn, reused bool, err error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.conn != nil && d.conn.Context().Err() == nil {
		return d.conn, true, nil
	}
	addrs, err := d.server.addresses(ctx, d.server.Host, d.server.port(853))
	if err != nil {
		return nil, false, err
	}
	d.conn, err = floDial(ctx, addrs, func(ctx context.Context, addr string) (*quic.Conn, error) {
		return quic.DialAddr(ctx, addr, d.server.tls(d.server.Host, "doq"), floQUIC())
	}, func(c *quic.Conn) { _ = c.CloseWithError(0, "") })
	if err != nil {
		d.conn = nil
	}
	return d.conn, false, err
}

func (d *floDoQ) reset() {
	d.mu.Lock()
	conn := d.conn
	d.conn = nil
	d.mu.Unlock()
	if conn != nil {
		time.AfterFunc(floGrace, func() { _ = conn.CloseWithError(0, "") })
	}
}

func (d *floDoQ) once(ctx context.Context, conn *quic.Conn, query []byte) ([]byte, error) {
	stream, err := conn.OpenStreamSync(ctx)
	if err != nil {
		return nil, err
	}
	deadline, _ := ctx.Deadline()
	_ = stream.SetDeadline(deadline)
	if _, err := stream.Write(floPrefixed(query)); err != nil {
		return nil, err
	}
	_ = stream.Close()
	response, err := floReadPrefixed(stream)
	if err != nil {
		stream.CancelRead(0)
	}
	return response, err
}

func (d *floDoQ) exchange(query []byte, timeout time.Duration) ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	for {
		conn, reused, err := d.get(ctx)
		if err != nil {
			return nil, err
		}
		response, err := d.once(ctx, conn, query)
		if err == nil {
			return response, nil
		}
		d.mu.Lock()
		if d.conn == conn {
			d.conn = nil
		}
		d.mu.Unlock()
		_ = conn.CloseWithError(0, "")
		if !reused || ctx.Err() != nil {
			return nil, err
		}
	}
}

// --- DoH (HTTP/2) et DoH3 (HTTP/3)

type floDoH struct {
	server    *floServer
	h3        bool
	mu        sync.Mutex
	transport http.RoundTripper
	tcp       *floDoH       // même serveur en HTTP/2, quand HTTP/3 ne passe pas
	onTCP     bool          // HTTP/3 ne passe pas : HTTP/2 en attendant
	triedAt   time.Time     // dernier essai de HTTP/3
	typical   time.Duration // durée habituelle d'une réponse HTTP/3
	verifying bool
	step      int                                 // rang dans floH3Steps
	backAt    time.Time                           // dernier retour à HTTP/3
	onSwitch  func(err error, next time.Duration) // HTTP/3 abandonné (err) ou retrouvé (nil)
	note      func(proto string, start time.Time, err error)
}

// Attente avant de réessayer HTTP/3, seulement si le DNS sert. Elle s'allonge quand il décroche à répétition.
var floH3Steps = []time.Duration{time.Minute, 5 * time.Minute, 15 * time.Minute}

// Un HTTP/3 qui a tenu plus longtemps repart de la première attente.
const floH3Stable = 10 * time.Minute

func (d *floDoH) get() http.RoundTripper {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.transport != nil {
		return d.transport
	}
	resolve := func(ctx context.Context, addr string) ([]string, error) {
		host, portText, err := net.SplitHostPort(addr)
		if err != nil {
			return nil, err
		}
		port, _ := strconv.Atoi(portText)
		return d.server.addresses(ctx, host, port)
	}
	if d.h3 {
		d.transport = &http3.Transport{
			TLSClientConfig: d.server.tls(""),
			QUICConfig:      floQUIC(),
			Dial: func(ctx context.Context, addr string, tlsConf *tls.Config, conf *quic.Config) (*quic.Conn, error) {
				addrs, err := resolve(ctx, addr)
				if err != nil {
					return nil, err
				}
				return floDial(ctx, addrs, func(ctx context.Context, addr string) (*quic.Conn, error) {
					return quic.DialAddr(ctx, addr, tlsConf, conf)
				}, func(c *quic.Conn) { _ = c.CloseWithError(0, "") })
			},
		}
		return d.transport
	}
	dialer := &net.Dialer{KeepAlive: -1}
	d.transport = &http.Transport{
		DialContext: func(ctx context.Context, network, addr string) (net.Conn, error) {
			addrs, err := resolve(ctx, addr)
			if err != nil {
				return nil, err
			}
			return floDial(ctx, addrs, func(ctx context.Context, addr string) (net.Conn, error) {
				return dialer.DialContext(ctx, network, addr)
			}, func(c net.Conn) { c.Close() })
		},
		TLSClientConfig:    d.server.tls(""),
		ForceAttemptHTTP2:  true,
		DisableCompression: true,
		IdleConnTimeout:    30 * time.Second,
	}
	return d.transport
}

// useH3 remet HTTP/3 en premier : il passe de nouveau, ou le réseau a changé.
func (d *floDoH) useH3() {
	d.mu.Lock()
	d.onTCP, d.step, d.backAt = false, 0, time.Time{}
	d.mu.Unlock()
}

func (d *floDoH) overTCP() bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.onTCP
}

// patience : au-delà de ce délai sans réponse HTTP/3, la question part aussi en HTTP/2.
func (d *floDoH) patience(timeout time.Duration) time.Duration {
	d.mu.Lock()
	defer d.mu.Unlock()
	return min(max(700*time.Millisecond, 3*d.typical), timeout*2/5)
}

func (d *floDoH) postH3(query []byte, timeout time.Duration) ([]byte, error) {
	start := time.Now()
	response, err := d.post(query, timeout)
	if err == nil {
		d.mu.Lock()
		if d.typical == 0 {
			d.typical = time.Since(start)
		}
		d.typical = (4*d.typical + time.Since(start)) / 5
		d.mu.Unlock()
	}
	return response, err
}

// exchange interroge en HTTP/3 ou HTTP/2. Si HTTP/3 tarde, la même question part aussi en HTTP/2 vers le même
// serveur : un réseau qui bloque ou ralentit l'UDP ne doit pas passer pour une panne du serveur.
func (d *floDoH) exchange(query []byte, timeout time.Duration) ([]byte, error) {
	return d.race(query, timeout, d.patience(timeout))
}

func (d *floDoH) race(query []byte, timeout, patience time.Duration) ([]byte, error) {
	if d.tcp == nil {
		return d.post(query, timeout)
	}
	if d.overTCP() {
		return d.tcp.post(query, timeout)
	}
	type result struct {
		response []byte
		err      error
	}
	h3, tcp := make(chan result, 1), make(chan result, 1)
	go func() {
		response, err := d.postH3(query, timeout)
		h3 <- result{response, err}
	}()
	select {
	case r := <-h3:
		if r.err == nil {
			return r.response, nil
		}
		h3 <- r
	case <-time.After(patience):
	}
	go func() {
		response, err := d.tcp.post(query, timeout)
		tcp <- result{response, err}
	}()
	select {
	case r := <-h3:
		if r.err == nil {
			return r.response, nil
		}
		second := <-tcp
		if second.err == nil {
			go d.verifyH3(query, timeout)
		}
		return second.response, second.err
	case r := <-tcp:
		if r.err != nil {
			late := <-h3
			return late.response, late.err
		}
		go func() {
			select {
			case late := <-h3:
				if late.err == nil {
					return // HTTP/3 était seulement un peu plus lent
				}
			case <-time.After(d.patience(timeout)):
			}
			d.verifyH3(query, timeout)
		}()
		return r.response, nil
	}
}

// verifyH3 : HTTP/3 est resté muet alors que HTTP/2 répond. Il n'est mis de côté que s'il est aussi muet sur une
// connexion neuve.
func (d *floDoH) verifyH3(query []byte, timeout time.Duration) {
	d.mu.Lock()
	if d.verifying || d.onTCP {
		d.mu.Unlock()
		return
	}
	d.verifying = true
	d.mu.Unlock()
	d.drop()
	_, err := d.postH3(query, timeout)
	d.mu.Lock()
	d.verifying, d.onTCP, d.triedAt = false, err != nil, time.Now()
	if err != nil {
		if !d.backAt.IsZero() && time.Since(d.backAt) < floH3Stable {
			d.step = min(d.step+1, len(floH3Steps)-1)
		} else {
			d.step = 0
		}
	}
	next := floH3Steps[d.step]
	d.mu.Unlock()
	if err != nil && d.onSwitch != nil {
		d.onSwitch(err, next)
	}
}

// retryH3 réessaie HTTP/3, le protocole choisi, et le reprend dès qu'il répond.
func (d *floDoH) retryH3(query []byte, timeout time.Duration) {
	d.mu.Lock()
	due := d.onTCP && time.Since(d.triedAt) >= floH3Steps[d.step]
	if due {
		d.triedAt = time.Now()
	}
	d.mu.Unlock()
	if !due {
		return
	}
	d.drop()
	_, err := d.postH3(query, timeout)
	d.mu.Lock()
	if err != nil {
		d.step = min(d.step+1, len(floH3Steps)-1)
	} else {
		d.onTCP, d.backAt = false, time.Now()
	}
	d.mu.Unlock()
	if err == nil && d.onSwitch != nil {
		d.onSwitch(nil, 0)
	}
}

func (d *floDoH) reset() {
	if d.tcp != nil {
		d.tcp.reset()
	}
	d.drop()
}

func (d *floDoH) drop() {
	d.mu.Lock()
	transport := d.transport
	d.transport = nil
	d.mu.Unlock()
	switch t := transport.(type) {
	case *http3.Transport:
		time.AfterFunc(floGrace, func() { _ = t.Close() })
	case *http.Transport:
		t.CloseIdleConnections()
		time.AfterFunc(floGrace, t.CloseIdleConnections)
	}
}

func (d *floDoH) post(query []byte, timeout time.Duration) (response []byte, err error) {
	if d.note != nil {
		start := time.Now()
		defer func() {
			proto := "DoH"
			if d.h3 {
				proto = "DoH3"
			}
			d.note(proto, start, err)
		}()
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, d.server.URL, bytes.NewReader(query))
	if err != nil {
		return nil, err
	}
	if port := d.server.Port; port > 0 && port != 443 && req.URL.Port() == "" {
		req.URL.Host = net.JoinHostPort(req.URL.Hostname(), strconv.Itoa(port))
	}
	if d.server.Get {
		values := req.URL.Query()
		values.Set("dns", base64.RawURLEncoding.EncodeToString(query))
		req.Method, req.URL.RawQuery = http.MethodGet, values.Encode()
		req.Body, req.GetBody, req.ContentLength = nil, nil, 0
	} else {
		req.Header.Set("Content-Type", "application/dns-message")
	}
	req.Header.Set("Accept", "application/dns-message")
	resp, err := d.get().RoundTrip(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	return io.ReadAll(io.LimitReader(resp.Body, int64(MaxDNSPacketSize)+1))
}

// floPad complète la question à un multiple de 128 octets (RFC 8467) : sa taille ne trahit plus le nom demandé.
// Le sous-réseau du client (ECS), s'il y en a un, est retiré.
func floPad(query []byte) []byte {
	msg := dns.Msg{Data: slices.Clone(query)}
	if msg.Unpack() != nil {
		return query
	}
	msg.Pseudo = slices.DeleteFunc(msg.Pseudo, func(rr dns.RR) bool {
		switch rr.(type) {
		case *dns.SUBNET, *dns.PADDING:
			return true
		}
		return false
	})
	if msg.UDPSize == 0 {
		msg.UDPSize = uint16(MaxDNSPacketSize)
	}
	if msg.Pack() != nil {
		return query
	}
	size := len(msg.Data) + 4 // code et longueur de l'option
	out, err := addEDNS0PaddingIfNoneFound(&msg, msg.Data, (128-size%128)%128)
	if err != nil {
		return query
	}
	return out
}
