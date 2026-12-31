package main

// Coupe-circuit : tout le trafic de l'iPhone entre dans le tunnel, puis ressort directement d'ici vers sa destination.
// Toute question DNS, vers n'importe quel serveur, reçoit la réponse de FloDNS. Aucun serveur intermédiaire.

import (
	"context"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/netip"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"gvisor.dev/gvisor/pkg/buffer"
	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/header"
	"gvisor.dev/gvisor/pkg/tcpip/link/channel"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv4"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv6"
	"gvisor.dev/gvisor/pkg/tcpip/stack"
	"gvisor.dev/gvisor/pkg/tcpip/transport/tcp"
	"gvisor.dev/gvisor/pkg/tcpip/transport/udp"
	"gvisor.dev/gvisor/pkg/waiter"
)

const (
	floMTU      = 4200
	floMaxTCP   = 256
	floMaxUDP   = 200
	floTCPWait  = 10 * time.Second
	floUDPIdle  = time.Minute
	floHelloMax = 16 << 10
)

var floTunnelDNS = netip.AddrFrom4([4]byte{198, 18, 0, 2})

type floNet struct {
	e      *floEngine
	stack  *stack.Stack
	link   *channel.Endpoint
	output atomic.Pointer[func([]byte)]
	cancel context.CancelFunc
	tcps   atomic.Int64
	udps   atomic.Int64
	mu     sync.Mutex
	open   map[net.Conn]struct{}
	nat64  netip.Prefix // réseau mobile sans IPv4
}

func floNewNet(e *floEngine) (*floNet, error) {
	n := &floNet{e: e, open: map[net.Conn]struct{}{}, link: channel.New(512, floMTU, "")}
	n.stack = stack.New(stack.Options{
		NetworkProtocols:   []stack.NetworkProtocolFactory{ipv4.NewProtocol, ipv6.NewProtocol},
		TransportProtocols: []stack.TransportProtocolFactory{tcp.NewProtocol, udp.NewProtocol},
	})
	sack := tcpip.TCPSACKEnabled(true)
	n.stack.SetTransportProtocolOption(tcp.ProtocolNumber, &sack)
	// Tampons réduits : l'extension est tuée au-delà de 50 Mo.
	receive := tcpip.TCPReceiveBufferSizeRangeOption{Min: 4 << 10, Default: 24 << 10, Max: 32 << 10}
	n.stack.SetTransportProtocolOption(tcp.ProtocolNumber, &receive)
	send := tcpip.TCPSendBufferSizeRangeOption{Min: 4 << 10, Default: 24 << 10, Max: 32 << 10}
	n.stack.SetTransportProtocolOption(tcp.ProtocolNumber, &send)
	if err := n.stack.CreateNIC(1, n.link); err != nil {
		return nil, errors.New(err.String())
	}
	n.stack.SetPromiscuousMode(1, true)
	n.stack.SetSpoofing(1, true)
	n.stack.SetRouteTable([]tcpip.Route{{Destination: header.IPv4EmptySubnet, NIC: 1}, {Destination: header.IPv6EmptySubnet, NIC: 1}})
	n.stack.SetTransportProtocolHandler(tcp.ProtocolNumber, tcp.NewForwarder(n.stack, 0, floMaxTCP, n.tcp).HandlePacket)
	n.stack.SetTransportProtocolHandler(udp.ProtocolNumber, udp.NewForwarder(n.stack, n.udp).HandlePacket)
	ctx, cancel := context.WithCancel(context.Background())
	n.cancel = cancel
	go func() {
		for {
			pkt := n.link.ReadContext(ctx)
			if pkt == nil {
				return
			}
			view := pkt.ToView()
			if output := n.output.Load(); output != nil {
				(*output)(view.AsSlice())
			}
			view.Release()
			pkt.DecRef()
		}
	}()
	return n, nil
}

func (n *floNet) close() {
	n.cancel()
	n.cut()
	n.link.Close()
	go n.stack.Close()
}

// cut ferme les connexions en cours : après un changement de réseau, elles sont mortes.
func (n *floNet) cut() {
	n.mu.Lock()
	defer n.mu.Unlock()
	for conn := range n.open {
		conn.Close()
	}
	n.nat64 = netip.Prefix{}
}

func (n *floNet) keep(conn net.Conn) {
	n.mu.Lock()
	defer n.mu.Unlock()
	n.open[conn] = struct{}{}
}

func (n *floNet) drop(conn net.Conn) {
	n.mu.Lock()
	delete(n.open, conn)
	n.mu.Unlock()
	conn.Close()
}

// inject reçoit un paquet de l'iPhone. Seuls TCP et UDP sont traités.
func (n *floNet) inject(packet []byte, output func([]byte)) {
	if len(packet) < 40 && packet[0]>>4 != 4 || len(packet) < 20 {
		return
	}
	if n.output.Load() == nil {
		n.output.Store(&output)
	}
	protocol, inner := ipv4.ProtocolNumber, packet[9]
	if packet[0]>>4 == 6 {
		protocol, inner = ipv6.ProtocolNumber, packet[6]
	}
	if inner == 1 || inner == 58 {
		return
	}
	pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(packet)})
	n.link.InjectInbound(protocol, pkt)
	pkt.DecRef()
}

// barred dit si cette adresse est refusée : service bloqué, DNS public, ou DNS chiffré (port 853) d'un autre serveur.
func (e *floEngine) barred(target netip.AddrPort) bool {
	if slices.Contains(e.known, target.Addr()) {
		return false
	}
	if target.Port() == 853 {
		return true
	}
	nets := e.wall.nets.Load()
	return nets != nil && floWithin(*nets, target.Addr())
}

// barredName rend le filtre qui refuse ce nom, lu dans la connexion elle-même.
func (e *floEngine) barredName(name string) string {
	if name == "" || e.lifted(name) > 0 || e.allowedByUser(name) {
		return ""
	}
	if source := e.blockedBy(name); source != "" {
		return source
	}
	if e.personal.match(name) {
		return "Règle personnelle"
	}
	return ""
}

func (e *floEngine) hasFilters() bool {
	return len(e.guards) > 0 || len(e.cfg.Lists) > 0 || len(e.personal.hashes) > 0
}

func (n *floNet) tcp(r *tcp.ForwarderRequest) {
	target := r.ID().Local
	if n.tcps.Add(1) > floMaxTCP {
		n.tcps.Add(-1)
		r.Complete(true)
		return
	}
	defer n.tcps.Add(-1)
	var endpoint tcpip.Endpoint
	accept := func() *gonet.TCPConn {
		var queue waiter.Queue
		ep, err := r.CreateEndpoint(&queue)
		r.Complete(err != nil)
		if err != nil {
			return nil
		}
		endpoint = ep
		return gonet.NewTCPConn(&queue, ep)
	}
	switch {
	case target.Port() == 53:
		if conn := accept(); conn != nil {
			defer conn.Close()
			for {
				_ = conn.SetDeadline(time.Now().Add(floTCPWait))
				query, err := floReadPrefixed(conn)
				if err != nil {
					return
				}
				answer := floResolve(query)
				if len(answer) == 0 {
					return
				}
				if _, err := conn.Write(floPrefixed(answer)); err != nil {
					return
				}
			}
		}
		return
	case target.Addr() == floTunnelDNS:
		// iOS peut couper la boucle locale entre l'appli et l'extension : la liaison passe alors par ici.
		if int(target.Port()) != n.e.cfg.Port {
			r.Complete(true)
		} else if conn := accept(); conn != nil {
			n.e.answer(conn)
		}
		return
	case n.e.barred(target):
		r.Complete(true)
		n.e.refuse(target.Addr(), "TCP "+strconv.Itoa(int(target.Port())))
		return
	}
	out, err := n.dial("tcp", target)
	if err != nil {
		r.Complete(true)
		return
	}
	n.keep(out)
	defer n.drop(out)
	conn := accept()
	if conn == nil {
		return
	}
	defer conn.Close()
	if target.Port() == 443 && !slices.Contains(n.e.known, target.Addr()) {
		hello, name := floReadHello(conn)
		source := n.e.barredName(name)
		if name != "" && floProbeNow.on.Load() { // un nom déjà connu d'iOS n'est plus demandé au DNS
			floProbeNow.note(name, []netip.Addr{target.Addr()}, n.e.lands, source != "")
		}
		if source != "" {
			endpoint.Abort()
			n.e.refuseName(name, source)
			return
		}
		if len(hello) > 0 {
			if _, err := out.Write(hello); err != nil {
				endpoint.Abort()
				return
			}
		}
	}
	if floSplice(conn, out.(*net.TCPConn)) != nil {
		endpoint.Abort()
	}
}

var floBuffers = sync.Pool{New: func() any { b := make([]byte, 8<<10); return &b }}

type (
	floOnlyReader struct{ io.Reader }
	floOnlyWriter struct{ io.Writer }
)

func floCopy(to io.Writer, from io.Reader) error {
	b := floBuffers.Get().(*[]byte)
	defer floBuffers.Put(b)
	_, err := io.CopyBuffer(floOnlyWriter{to}, floOnlyReader{from}, *b)
	return err
}

type floHalf interface {
	net.Conn
	CloseWrite() error
}

func floSplice(a, b floHalf) error {
	up := make(chan error, 1)
	go func() {
		err := floCopy(b, a)
		if err != nil {
			b.Close()
		} else {
			_ = b.CloseWrite()
			_ = b.SetReadDeadline(time.Now().Add(10 * time.Minute))
		}
		up <- err
	}()
	err := floCopy(a, b)
	if err != nil {
		a.Close()
	} else {
		_ = a.CloseWrite()
		_ = a.SetReadDeadline(time.Now().Add(30 * time.Second))
	}
	if other := <-up; err == nil && !errors.Is(other, syscall.ETIMEDOUT) {
		var timeout net.Error
		if errors.As(other, &timeout) && timeout.Timeout() {
			return nil
		}
		return other
	}
	return err
}

func (n *floNet) udp(r *udp.ForwarderRequest) bool {
	target := r.ID().Local
	switch {
	case target.Addr().IsMulticast():
		return true
	case target.Port() == 53:
	case target.Addr() == floTunnelDNS:
		return false
	case n.e.barred(target):
		n.e.refuse(target.Addr(), "UDP "+strconv.Itoa(int(target.Port())))
		return false
	case target.Port() == 443 && n.e.hasFilters() && !slices.Contains(n.e.known, target.Addr()):
		return false // HTTP/3 cache le nom du site : les applis passent aussitôt en HTTP/2, où il se lit
	}
	if n.udps.Add(1) > floMaxUDP {
		n.udps.Add(-1)
		return true
	}
	var queue waiter.Queue
	ep, err := r.CreateEndpoint(&queue)
	if err != nil {
		n.udps.Add(-1)
		return false
	}
	conn := gonet.NewUDPConn(&queue, ep)
	go func() {
		defer n.udps.Add(-1)
		defer conn.Close()
		if target.Port() == 53 {
			n.dns(conn)
			return
		}
		out, err := n.dial("udp", target)
		if err != nil {
			return
		}
		n.keep(out)
		defer n.drop(out)
		var last atomic.Int64
		last.Store(time.Now().UnixNano())
		go func() {
			floDatagrams(out, conn, &last)
			out.Close()
		}()
		floDatagrams(conn, out, &last)
	}()
	return true
}

func (n *floNet) dns(conn net.Conn) {
	b := floBuffers.Get().(*[]byte)
	defer floBuffers.Put(b)
	for {
		_ = conn.SetReadDeadline(time.Now().Add(floTCPWait))
		size, err := conn.Read(*b)
		if err != nil {
			return
		}
		if size < MinDNSPacketSize {
			continue
		}
		if answer := floResolve(slices.Clone((*b)[:size])); len(answer) > 0 {
			_, _ = conn.Write(answer)
		}
	}
}

// floDatagrams s'arrête quand plus rien ne passe, dans aucun sens.
func floDatagrams(to, from net.Conn, last *atomic.Int64) {
	b := floBuffers.Get().(*[]byte)
	defer floBuffers.Put(b)
	for {
		_ = from.SetReadDeadline(time.Now().Add(floUDPIdle))
		size, err := from.Read(*b)
		if err != nil {
			var timeout net.Error
			if errors.As(err, &timeout) && timeout.Timeout() && time.Since(time.Unix(0, last.Load())) < floUDPIdle {
				continue
			}
			return
		}
		last.Store(time.Now().UnixNano())
		_, _ = to.Write((*b)[:size])
	}
}

func (n *floNet) dial(network string, target netip.AddrPort) (net.Conn, error) {
	dialer := net.Dialer{Timeout: floTCPWait, KeepAlive: -1}
	conn, err := dialer.Dial(network, target.String())
	if err == nil || !target.Addr().Is4() || !errors.Is(err, syscall.ENETUNREACH) && !errors.Is(err, syscall.EHOSTUNREACH) {
		return conn, err
	}
	addr, ok := n.translate(target.Addr())
	if !ok {
		return nil, err
	}
	return dialer.Dial(network, netip.AddrPortFrom(addr, target.Port()).String())
}

// translate donne l'adresse IPv6 équivalente sur un réseau mobile sans IPv4 (NAT64, RFC 7050).
func (n *floNet) translate(v4 netip.Addr) (netip.Addr, bool) {
	n.mu.Lock()
	prefix := n.nat64
	n.mu.Unlock()
	if !prefix.IsValid() {
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		found, err := net.DefaultResolver.LookupNetIP(ctx, "ip6", "ipv4only.arpa")
		if err != nil || len(found) == 0 {
			return netip.Addr{}, false
		}
		prefix = netip.PrefixFrom(found[0], 96).Masked()
		n.mu.Lock()
		n.nat64 = prefix
		n.mu.Unlock()
	}
	bytes, four := prefix.Addr().As16(), v4.As4()
	copy(bytes[12:], four[:])
	return netip.AddrFrom16(bytes), true
}

// floReadHello lit le début d'une connexion TLS et le nom demandé. Le contenu lu est toujours rendu, pour être transmis.
func floReadHello(conn net.Conn) (read []byte, name string) {
	_ = conn.SetReadDeadline(time.Now().Add(5 * time.Second))
	defer func() { _ = conn.SetReadDeadline(time.Time{}) }()
	chunk := make([]byte, 2048)
	for len(read) < floHelloMax {
		size, err := conn.Read(chunk)
		read = append(read, chunk[:size]...)
		if err != nil {
			return read, ""
		}
		if name, done := floServerName(read); done {
			return read, name
		}
	}
	return read, ""
}

// floServerName cherche le nom du serveur (SNI) dans un ClientHello. done est faux s'il manque des octets.
func floServerName(data []byte) (name string, done bool) {
	var hello []byte
	for rest := data; len(hello) < 4 || len(hello) < 4+int(hello[1])<<16+int(hello[2])<<8+int(hello[3]); {
		if len(rest) < 5 {
			return "", len(rest) > 0 && rest[0] != 22
		}
		size := int(binary.BigEndian.Uint16(rest[3:]))
		if rest[0] != 22 || size == 0 {
			return "", true
		}
		if len(rest) < 5+size {
			return "", false
		}
		hello = append(hello, rest[5:5+size]...)
		rest = rest[5+size:]
		if hello[0] != 1 {
			return "", true
		}
	}
	p := hello[4:]
	skip := func(width int) bool { // saute un champ précédé de sa longueur
		if len(p) < width {
			return false
		}
		size := 0
		for _, b := range p[:width] {
			size = size<<8 | int(b)
		}
		if len(p) < width+size {
			return false
		}
		p = p[width+size:]
		return true
	}
	if len(p) < 34 {
		return "", true
	}
	p = p[34:]
	if !skip(1) || !skip(2) || !skip(1) || len(p) < 2 {
		return "", true
	}
	p = p[2:]
	for len(p) >= 4 {
		kind, size := binary.BigEndian.Uint16(p), int(binary.BigEndian.Uint16(p[2:]))
		if len(p) < 4+size {
			break
		}
		if body := p[4 : 4+size]; kind == 0 && len(body) > 5 && body[2] == 0 {
			if length := int(binary.BigEndian.Uint16(body[3:])); len(body) >= 5+length {
				return strings.ToLower(strings.TrimSuffix(string(body[5:5+length]), ".")), true
			}
		}
		p = p[4+size:]
	}
	return "", true
}

// refuseName écrit au journal une connexion refusée d'après le nom qu'elle contient.
func (e *floEngine) refuseName(name, source string) {
	e.wall.mu.Lock()
	e.wall.refused++
	e.wall.mu.Unlock()
	e.mu.Lock()
	defer e.mu.Unlock()
	e.addRecentLocked(name, source)
	if e.level.Load() >= floLevelNormal {
		e.addQueryLocked(floQuery{T: time.Now().Unix(), Name: name, Type: "connexion", Status: "blocked", Source: source})
	}
}
