package main

// Recherche d'une nouvelle version de dnscrypt-proxy. Rien n'est envoyé : une simple lecture de la page des versions.

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"codeberg.org/miekg/dns"
)

var (
	floReleases    = "https://github.com/DNSCrypt/dnscrypt-proxy/releases/latest"
	floUpdateFirst = 2 * time.Minute
)

type floUpdate struct {
	CheckedAt int64  `json:"checkedAt"`
	Latest    string `json:"latest"`
	Told      string `json:"told"` // dernière version annoncée
}

// floTransport résout les hôtes avec nos propres serveurs, pas avec ceux de l'opérateur.
func floTransport() *http.Transport {
	dialer := &net.Dialer{Timeout: 10 * time.Second}
	return &http.Transport{
		DialContext: func(ctx context.Context, network, addr string) (net.Conn, error) {
			host, port, err := net.SplitHostPort(addr)
			if err != nil {
				return nil, err
			}
			if net.ParseIP(host) != nil || flo.Load() == nil {
				return dialer.DialContext(ctx, network, addr) // dans l'appli, le DNS d'iOS passe déjà par le tunnel
			}
			ips := append(floLookup(host, dns.TypeA), floLookup(host, dns.TypeAAAA)...)
			lastErr := errors.New("adresse introuvable : " + host)
			for _, ip := range ips {
				conn, err := dialer.DialContext(ctx, network, net.JoinHostPort(ip.String(), port))
				if err == nil {
					return conn, nil
				}
				lastErr = err
			}
			return nil, lastErr
		},
		TLSClientConfig: floTLS(""), ForceAttemptHTTP2: true,
	}
}

// floVersion découpe « 2.1.22 » en nombres, nil si ce n'est pas une version stable.
func floVersion(text string) []int {
	var out []int
	for _, part := range strings.Split(strings.TrimPrefix(text, "v"), ".") {
		n, err := strconv.Atoi(part)
		if err != nil || n < 0 {
			return nil
		}
		out = append(out, n)
	}
	return out
}

func floNewer(latest, installed string) bool {
	a, b := floVersion(latest), floVersion(installed)
	if a == nil || b == nil {
		return false
	}
	for i := range max(len(a), len(b)) {
		x, y := 0, 0
		if i < len(a) {
			x = a[i]
		}
		if i < len(b) {
			y = b[i]
		}
		if x != y {
			return x > y
		}
	}
	return false
}

// floLatest lit la version vers laquelle GitHub redirige, sans suivre la redirection.
func floLatest() (string, error) {
	transport := floTransport()
	defer transport.CloseIdleConnections()
	client := http.Client{
		Transport: transport, Timeout: 20 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	req, err := http.NewRequest(http.MethodHead, floReleases, nil)
	if err != nil {
		return "", err
	}
	req.Header.Set("User-Agent", "FloDNS")
	resp, err := client.Do(req)
	if err != nil {
		return "", err
	}
	resp.Body.Close()
	location, err := url.Parse(resp.Header.Get("Location"))
	if err != nil || location.Path == "" {
		return "", fmt.Errorf("réponse inattendue de GitHub (HTTP %d)", resp.StatusCode)
	}
	version := path.Base(location.Path)
	if floVersion(version) == nil {
		return "", errors.New("version illisible : " + version)
	}
	return version, nil
}

func (e *floEngine) updatePath() string { return filepath.Join(e.cfg.Dir, "update.json") }

func (e *floEngine) loadUpdate() {
	if raw, err := os.ReadFile(e.updatePath()); err == nil {
		_ = json.Unmarshal(raw, &e.update)
	}
}

// updateLoop vérifie à la fréquence choisie.
func (e *floEngine) updateLoop() {
	if e.cfg.UpdateHours <= 0 {
		return
	}
	every := time.Duration(e.cfg.UpdateHours) * time.Hour
	wait := floUpdateFirst
	for {
		select {
		case <-e.stop:
			return
		case <-time.After(wait):
		}
		wait = 30 * time.Minute
		e.mu.Lock()
		online, left := e.online, every-time.Since(time.Unix(e.update.CheckedAt, 0))
		e.mu.Unlock()
		if left > 0 {
			wait = max(wait, left)
			continue
		}
		if !online {
			continue
		}
		if latest, err := floLatest(); err == nil {
			e.found(latest)
			wait = every
		}
	}
}

func (e *floEngine) found(latest string) {
	e.mu.Lock()
	e.update.CheckedAt, e.update.Latest = time.Now().Unix(), latest
	tell := floNewer(latest, AppVersion) && e.update.Told != latest
	if tell {
		e.update.Told = latest
		e.eventLocked("Mise à jour", "dnscrypt-proxy "+latest+" est disponible", "Relancer le build pour l'installer")
	}
	if raw, err := json.Marshal(e.update); err == nil {
		_ = os.WriteFile(e.updatePath(), raw, 0o600)
	}
	e.mu.Unlock()
	if send := floNotice.Load(); tell && send != nil && e.cfg.Notify {
		(*send)("Mise à jour disponible", "dnscrypt-proxy "+latest+" est sorti. Relancer le build de FloDNS pour l'installer.")
	}
}
