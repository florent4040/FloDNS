package main

// Mur : les adresses IP des services bloqués et des DNS publics sont routées vers le tunnel, qui refuse les connexions.
// Bloquer le nom ne suffit pas : une appli peut garder ses adresses en réserve ou utiliser son propre DNS.

import (
	"encoding/binary"
	"encoding/json"
	"maps"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"codeberg.org/miekg/dns"
)

const (
	floWallMax    = 300                // adresses apprises
	floWallKeep   = 7 * 24 * time.Hour // durée de vie d'une adresse apprise
	floSpareKeep  = 24 * time.Hour     // une adresse qui sert aussi à un nom autorisé reste joignable
	floSpareMax   = 60
	floSeenMax    = 3000
	floRelearn    = 10 * time.Minute
	floSeedsEvery = 3 * time.Hour
	floBypass     = "Contournement du DNS"
	floProbeZone  = ".flodns.example.com" // réponse locale, pour vérifier que le DNS d'iOS passe par le moteur
)

var (
	floWallGather = 2 * time.Second // regroupe les changements de routes
	floWallPause  = 10 * time.Second
)

// Réseaux partagés par des milliers de sites : jamais bloqués par adresse.
var floSharedNets = floPrefixes([]string{
	"104.16.0.0/12", "172.64.0.0/13", "162.158.0.0/15", "188.114.96.0/20", "2606:4700::/32", "2a06:98c0::/29", // Cloudflare
	"151.101.0.0/16", "199.232.0.0/16", "146.75.0.0/16", "2a04:4e42::/32", // Fastly
})

var floPublicDNS = floPrefixes([]string{
	"8.8.8.8", "8.8.4.4", "1.1.1.1", "1.0.0.1", "208.67.222.222", "208.67.220.220", "94.140.14.14", "94.140.15.15",
	"223.5.5.5", "223.6.6.6", "119.29.29.29", "1.12.12.12", "120.53.53.53", "114.114.114.114",
	"2001:4860:4860::8888", "2001:4860:4860::8844", "2606:4700:4700::1111", "2606:4700:4700::1001", "2400:3200::1", "2400:3200:baba::1",
})

var floPublicDNSNames = floServiceList(floService{Name: floBypass, Domains: []string{
	"dns.google", "dns.google.com", "cloudflare-dns.com", "one.one.one.one", "dns.cloudflare.com", "doh.opendns.com", "dns.opendns.com",
	"dns.nextdns.io", "adguard-dns.com", "dns.adguard.com", "doh.cleanbrowsing.org", "dns.alidns.com", "doh.pub", "dot.pub", "dns.pub",
	"doh.360.cn", "doh.dns.sb", "dns.sb",
}})

// Noms qu'Apple et Mozilla consultent avant de contourner le DNS du réseau. NXDOMAIN est la réponse qu'ils attendent.
var floCanaries = []string{"mask.icloud.com", "mask-h2.icloud.com", "use-application-dns.net"}

func floPrefixes(list []string) []netip.Prefix {
	var out []netip.Prefix
	for _, text := range list {
		if p, err := netip.ParsePrefix(strings.TrimSpace(text)); err == nil {
			out = append(out, p.Masked())
		} else if a, err := netip.ParseAddr(strings.TrimSpace(text)); err == nil {
			out = append(out, netip.PrefixFrom(a, a.BitLen()))
		}
	}
	return out
}

func floWithin(nets []netip.Prefix, addr netip.Addr) bool {
	return slices.ContainsFunc(nets, func(p netip.Prefix) bool { return p.Contains(addr) })
}

// floCarve retire hole de p.
func floCarve(p, hole netip.Prefix) []netip.Prefix {
	if !p.Overlaps(hole) {
		return []netip.Prefix{p}
	}
	if hole.Bits() <= p.Bits() {
		return nil
	}
	bytes := p.Addr().AsSlice()
	bytes[p.Bits()/8] |= 0x80 >> (p.Bits() % 8)
	upper, _ := netip.AddrFromSlice(bytes)
	return append(floCarve(netip.PrefixFrom(p.Addr(), p.Bits()+1), hole), floCarve(netip.PrefixFrom(upper, p.Bits()+1), hole)...)
}

// floGuard bloque un service par ses noms et, s'il a des réseaux ou apprend, par ses adresses.
type floGuard struct {
	floHashList
	domain string
	wild   [][2]string // « instagram.*.fbcdn.net » : début et fin
	learn  bool
	nets   []netip.Prefix
	seeds  []string
	spare  []string
	when   *floSchedule // nil : en permanence
}

func floNewGuard(s floService, when *floSchedule) floGuard {
	g := floGuard{learn: s.Learn, nets: floPrefixes(s.Nets), seeds: s.Seeds, spare: s.Spare, when: when}
	plain := s
	plain.Domains = nil
	for _, d := range s.Domains {
		if head, tail, ok := strings.Cut(d, "*"); ok {
			g.wild = append(g.wild, [2]string{head, tail})
		} else {
			plain.Domains = append(plain.Domains, d)
		}
	}
	if len(plain.Domains) > 0 {
		g.domain = plain.Domains[0]
	}
	g.floHashList = floServiceList(plain)
	return g
}

func (g *floGuard) match(name string) bool {
	for _, w := range g.wild {
		if len(name) >= len(w[0])+len(w[1]) && strings.HasPrefix(name, w[0]) && strings.HasSuffix(name, w[1]) {
			return true
		}
	}
	return g.floHashList.match(name)
}

func (g *floGuard) active(now time.Time) bool { return g.when == nil || g.when.active(now) }

// active suit la même règle que les horaires de dnscrypt-proxy.
func (s *floSchedule) active(now time.Time) bool {
	if !slices.Contains(s.Days, int(now.Weekday())) {
		return false
	}
	minutes := func(text string) int {
		h, m, _ := strings.Cut(text, ":")
		hours, _ := strconv.Atoi(h)
		mins, _ := strconv.Atoi(m)
		return hours*60 + mins
	}
	from, to, at := minutes(s.From), minutes(s.To), now.Hour()*60+now.Minute()
	if from == to {
		return true
	}
	if from > to {
		return at >= from || at < to
	}
	return at >= from && at < to
}

type floHeld struct {
	Service string `json:"service"`
	T       int64  `json:"t"`
}

type floLesson struct{ name, service string }

type floWall struct {
	mu      sync.Mutex
	path    string
	held    map[netip.Addr]floHeld
	spared  map[netip.Addr]int64 // joignable jusqu'à cette heure
	seen    map[netip.Addr]int64 // vue dans la réponse d'un nom autorisé
	asked   map[string]time.Time
	noted   map[netip.Addr]time.Time
	sent    string
	routes  int
	nets    atomic.Pointer[[]netip.Prefix]
	refused int64
	queue   chan floLesson
	kick    chan struct{}
}

type floWallFile struct {
	Held   map[netip.Addr]floHeld `json:"held"`
	Spared map[netip.Addr]int64   `json:"spared"`
}

func floLoadWall(dir string) *floWall {
	w := &floWall{
		path: filepath.Join(dir, "adresses.json"), held: map[netip.Addr]floHeld{}, spared: map[netip.Addr]int64{},
		seen: map[netip.Addr]int64{}, asked: map[string]time.Time{}, noted: map[netip.Addr]time.Time{},
		queue: make(chan floLesson, 64), kick: make(chan struct{}, 1),
	}
	var file floWallFile
	if raw, err := os.ReadFile(w.path); err == nil && json.Unmarshal(raw, &file) == nil {
		if file.Held != nil {
			w.held = file.Held
		}
		if file.Spared != nil {
			w.spared = file.Spared
		}
	}
	return w
}

func (w *floWall) changed() {
	select {
	case w.kick <- struct{}{}:
	default:
	}
}

func (w *floWall) trimLocked(services map[string]bool) {
	now := time.Now().Unix()
	maps.DeleteFunc(w.held, func(_ netip.Addr, h floHeld) bool {
		return now-h.T > int64(floWallKeep.Seconds()) || !services[h.Service]
	})
	maps.DeleteFunc(w.spared, func(_ netip.Addr, until int64) bool { return until <= now })
	for len(w.held) > floWallMax {
		oldest, at := netip.Addr{}, int64(1<<62)
		for a, h := range w.held {
			if h.T < at {
				oldest, at = a, h.T
			}
		}
		delete(w.held, oldest)
	}
}

func (w *floWall) save() {
	w.mu.Lock()
	raw, err := json.Marshal(floWallFile{w.held, w.spared})
	w.mu.Unlock()
	if err == nil {
		_ = os.WriteFile(w.path, raw, 0o600)
	}
}

// ask met un nom bloqué dans la file, une fois toutes les 10 minutes au plus.
func (w *floWall) ask(name, service string) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if time.Since(w.asked[name]) < floRelearn {
		return
	}
	select {
	case w.queue <- floLesson{name, service}:
		if len(w.asked) > 500 {
			clear(w.asked)
		}
		w.asked[name] = time.Now()
	default:
	}
}

// hold retient les adresses d'un service bloqué, sauf celles qui servent aussi ailleurs.
func (w *floWall) hold(service string, addrs []netip.Addr) {
	now := time.Now().Unix()
	w.mu.Lock()
	defer w.mu.Unlock()
	for _, a := range addrs {
		if !a.IsGlobalUnicast() || a.IsPrivate() || floWithin(floSharedNets, a) || w.spared[a] > now || now-w.seen[a] < int64(floSpareKeep.Seconds()) {
			continue
		}
		if _, known := w.held[a]; !known {
			w.changed()
		}
		w.held[a] = floHeld{service, now}
	}
}

// release rend joignables les adresses d'un nom autorisé. until vaut 0 sans limite particulière.
func (w *floWall) release(guards []floGuard, addrs []netip.Addr, until int64) {
	now := time.Now().Unix()
	w.mu.Lock()
	defer w.mu.Unlock()
	for _, a := range addrs {
		if until == 0 {
			if len(w.seen) >= floSeenMax {
				clear(w.seen)
			}
			w.seen[a] = now
		}
		_, held := w.held[a]
		if !held && !slices.ContainsFunc(guards, func(g floGuard) bool { return floWithin(g.nets, a) }) {
			continue
		}
		delete(w.held, a)
		if w.spared[a] <= now {
			w.changed()
		}
		w.spared[a] = max(w.spared[a], until, now)
		if until == 0 {
			w.spared[a] = now + int64(floSpareKeep.Seconds())
		}
	}
}

func floAddrs(msg *dns.Msg) []netip.Addr {
	var out []netip.Addr
	for _, rr := range msg.Answer {
		switch rr := rr.(type) {
		case *dns.A:
			out = append(out, rr.A.Addr)
		case *dns.AAAA:
			out = append(out, rr.AAAA.Addr)
		}
	}
	return out
}

// addresses demande les vraies adresses d'un nom au serveur chiffré, sans passer par les filtres ni le journal.
func (e *floEngine) addresses(name string) []netip.Addr {
	e.mu.Lock()
	st, usable := e.servers[e.current], e.online && !e.allDown
	e.mu.Unlock()
	if !usable {
		return nil
	}
	var out []netip.Addr
	for _, rrType := range []uint16{dns.TypeA, dns.TypeAAAA} {
		msg := dns.NewMsg(name+".", rrType)
		if msg == nil {
			return nil
		}
		msg.RecursionDesired = true
		msg.UDPSize = uint16(MaxDNSPacketSize)
		if msg.Pack() != nil {
			return nil
		}
		ps := NewPluginsState(e.proxy, "local_doh", nil, e.proxy.xTransport.mainProto, time.Now())
		ps.questionMsg = msg
		ps.sessionData["flo_quiet"] = true
		response, err := st.exchange(e.proxy, &ps, msg.Data, st.limit(e.timeout))
		if err != nil {
			continue
		}
		answer := dns.Msg{Data: response}
		if answer.Unpack() == nil {
			out = append(out, floAddrs(&answer)...)
		}
	}
	return out
}

func (e *floEngine) allowedByUser(name string) bool {
	return slices.ContainsFunc(floDomains(e.cfg.Allowed), func(d string) bool { return name == d || strings.HasSuffix(name, "."+d) })
}

func (e *floEngine) learnLoop() {
	if len(e.guards) == 0 {
		return
	}
	timer := time.NewTimer(3 * time.Second)
	defer timer.Stop()
	var wake chan struct{} // écouté seulement quand plus rien n'est demandé
	for {
		select {
		case <-e.stop:
			return
		case <-wake:
			wake = nil
			timer.Reset(3 * time.Second)
		case lesson := <-e.wall.queue:
			e.wall.hold(lesson.service, e.addresses(lesson.name))
		case <-timer.C:
			e.mu.Lock()
			ready := e.online && !e.allDown && time.Since(e.lastQuery) < 2*time.Minute
			e.mu.Unlock()
			if !ready {
				if e.quiet() {
					wake = e.wakes[1]
				} else {
					timer.Reset(time.Minute)
				}
				continue
			}
			for i := range e.guards {
				g := &e.guards[i]
				if !g.active(time.Now()) {
					continue
				}
				for _, name := range g.spare {
					if e.blockedBy(name) == "" {
						e.wall.release(e.guards, e.addresses(name), 0)
					}
				}
				for _, name := range g.seeds {
					if !e.allowedByUser(name) {
						e.wall.hold(g.name, e.addresses(name))
					}
				}
			}
			timer.Reset(floSeedsEvery)
		}
	}
}

// walls rend les routes à prendre, vides pendant une pause des filtres.
func (e *floEngine) walls() []netip.Prefix {
	now := time.Now()
	e.mu.Lock()
	paused := e.lift.Until > now.Unix()
	e.mu.Unlock()
	if paused {
		return nil
	}
	var nets []netip.Prefix
	strong := false // un service au moins est bloqué par ses adresses
	services, known := map[string]bool{}, map[string]bool{}
	for i := range e.guards {
		g := &e.guards[i]
		known[g.name] = true
		if g.active(now) {
			nets = append(nets, g.nets...)
			services[g.name] = g.learn
			strong = strong || g.learn || len(g.nets) > 0
		}
	}
	w := e.wall
	w.mu.Lock()
	w.trimLocked(known)
	holes := slices.Collect(maps.Keys(w.spared))
	slices.SortFunc(holes, func(a, b netip.Addr) int { return int(w.spared[b] - w.spared[a]) })
	for _, a := range holes[:min(len(holes), floSpareMax)] {
		bits := 32
		if a.Is6() {
			bits = 64
		}
		hole := netip.PrefixFrom(a, bits).Masked()
		var left []netip.Prefix
		for _, p := range nets {
			left = append(left, floCarve(p, hole)...)
		}
		nets = left
	}
	for a, h := range w.held {
		if services[h.Service] && !floWithin(nets, a) {
			nets = append(nets, netip.PrefixFrom(a, a.BitLen()))
		}
	}
	w.mu.Unlock()
	if e.cfg.NoBypass {
		for _, p := range floPublicDNS {
			// L'IPv6 n'entre dans le tunnel que si un service est bloqué.
			if !slices.Contains(e.known, p.Addr()) && (p.Addr().Is4() || strong || e.cfg.Full) {
				nets = append(nets, p)
			}
		}
	}
	slices.SortFunc(nets, func(a, b netip.Prefix) int {
		if c := a.Addr().Compare(b.Addr()); c != 0 {
			return c
		}
		return a.Bits() - b.Bits()
	})
	return slices.Compact(nets)
}

// floRoutes : adresse et masque en IPv4, adresse et longueur en IPv6.
type floRoutes struct {
	V4 [][2]string `json:"v4"`
	V6 [][2]string `json:"v6"`
}

func (e *floEngine) routes() string {
	out := floRoutes{V4: [][2]string{}, V6: [][2]string{}}
	nets := e.walls()
	for _, p := range nets {
		if p.Addr().Is4() {
			var mask [4]byte
			binary.BigEndian.PutUint32(mask[:], ^uint32(0)<<(32-p.Bits()))
			out.V4 = append(out.V4, [2]string{p.Addr().String(), netip.AddrFrom4(mask).String()})
		} else {
			out.V6 = append(out.V6, [2]string{p.Addr().String(), strconv.Itoa(p.Bits())})
		}
	}
	raw, _ := json.Marshal(out)
	e.wall.nets.Store(&nets)
	e.wall.mu.Lock()
	e.wall.routes = len(nets)
	e.wall.mu.Unlock()
	return string(raw)
}

var floRouter atomic.Pointer[func(routes string)]

// wallLoop envoie les routes au tunnel quand elles changent, sans jamais les envoyer en rafale.
// wallNext rend l'attente avant le prochain changement prévu : horaire ou fin de pause. 0 : rien n'est prévu.
func (e *floEngine) wallNext(now time.Time) time.Duration {
	next := time.Duration(0)
	at := func(when time.Time) {
		if wait := when.Sub(now); wait > 0 && (next == 0 || wait < next) {
			next = wait
		}
	}
	for _, g := range e.guards {
		at(now.Add(time.Hour)) // adresses expirées
		if g.when == nil {
			continue
		}
		for _, text := range []string{g.when.From, g.when.To, "00:00"} {
			if clock, err := time.Parse("15:04", text); err == nil {
				today := time.Date(now.Year(), now.Month(), now.Day(), clock.Hour(), clock.Minute(), 0, 0, now.Location())
				at(today)
				at(today.AddDate(0, 0, 1))
			}
		}
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	at(time.Unix(e.lift.Until, 0))
	for _, until := range e.lift.Domains {
		at(time.Unix(until, 0))
	}
	return next
}

func (e *floEngine) wallLoop() {
	for {
		var timer <-chan time.Time
		var wake chan struct{}
		if wait := e.wallNext(time.Now()); wait > 0 {
			if e.quiet() {
				wake = e.wakes[2] // les minuteries s'arrêtent quand l'iPhone dort : la première requête rattrape l'horaire
			} else {
				wait = min(wait, time.Minute)
			}
			timer = time.After(wait + time.Second)
		}
		select {
		case <-e.stop:
			return
		case <-e.wall.kick:
			time.Sleep(floWallGather)
			select {
			case <-e.wall.kick:
			default:
			}
		case <-timer:
		case <-wake:
		}
		send := floRouter.Load()
		routes := e.routes()
		if send == nil || e.full != nil || flo.Load() != e {
			continue
		}
		e.wall.mu.Lock()
		same := routes == e.wall.sent
		e.wall.sent = routes
		e.wall.mu.Unlock()
		if same {
			continue
		}
		e.wall.save()
		e.detail("Adresses bloquées", strconv.Itoa(strings.Count(routes, "[\""))+" routes")
		(*send)(routes)
		select {
		case <-e.stop:
			return
		case <-time.After(floWallPause):
		}
	}
}

// --- Paquets refusés

// floRefuse fabrique la réponse qui ferme tout de suite la connexion : RST en TCP, port injoignable en UDP.
func floRefuse(p []byte) (out []byte, target netip.Addr, port string) {
	if len(p) < 20 {
		return nil, target, ""
	}
	v6 := p[0]>>4 == 6
	head, proto, size := int(p[0]&15)*4, p[9], 4
	if v6 {
		if len(p) < 40 {
			return nil, target, ""
		}
		head, proto, size = 40, p[6], 16
	} else if p[0]>>4 != 4 || head < 20 || binary.BigEndian.Uint16(p[6:])&0x1fff != 0 {
		return nil, target, ""
	}
	if len(p) < head+8 {
		return nil, target, ""
	}
	at := 12
	if v6 {
		at = 8
	}
	source, dest := p[at:at+size], p[at+size:at+2*size]
	target, _ = netip.AddrFromSlice(dest)
	number := strconv.Itoa(int(binary.BigEndian.Uint16(p[head+2:])))
	var body []byte
	switch {
	case proto == 6 && len(p) >= head+20:
		t := p[head:]
		flags := t[13]
		if flags&4 != 0 {
			return nil, target, ""
		}
		body = make([]byte, 20)
		copy(body[0:], t[2:4])
		copy(body[2:], t[0:2])
		body[12] = 5 << 4
		if flags&16 != 0 {
			copy(body[4:], t[8:12])
			body[13] = 4
		} else {
			length := uint32(max(0, len(t)-int(t[12]>>4)*4)) + uint32(flags>>1&1) + uint32(flags&1)
			binary.BigEndian.PutUint32(body[8:], binary.BigEndian.Uint32(t[4:])+length)
			body[13] = 4 | 16
		}
		port = "TCP " + number
	case proto == 17:
		quote := p[:min(len(p), head+8)]
		if v6 {
			quote = p[:min(len(p), 1232)]
		}
		body = append(make([]byte, 8), quote...)
		body[0], body[1] = 3, 3
		proto = 1
		if v6 {
			body[0], body[1] = 1, 4
			proto = 58
		}
		port = "UDP " + number
	default:
		return nil, target, ""
	}
	if v6 {
		out = make([]byte, 40, 40+len(body))
		out[0], out[6], out[7] = 0x60, proto, 64
		binary.BigEndian.PutUint16(out[4:], uint16(len(body)))
		copy(out[8:], dest)
		copy(out[24:], source)
	} else {
		out = make([]byte, 20, 20+len(body))
		out[0], out[8], out[9] = 0x45, 64, proto
		binary.BigEndian.PutUint16(out[2:], uint16(20+len(body)))
		copy(out[12:], dest)
		copy(out[16:], source)
		binary.BigEndian.PutUint16(out[10:], floFold(floChecksum(0, out)))
	}
	sum := uint32(0)
	if proto != 1 { // l'ICMP d'IPv4 n'a pas de pseudo-en-tête
		sum = floChecksum(floChecksum(uint32(proto)+uint32(len(body)), dest), source)
	}
	field := 2
	if proto == 6 {
		field = 16
	}
	binary.BigEndian.PutUint16(body[field:], floFold(floChecksum(sum, body)))
	return append(out, body...), target, port
}

// refuse compte la connexion et l'écrit au journal, une fois par minute et par adresse.
func (e *floEngine) refuse(target netip.Addr, port string) {
	w := e.wall
	w.mu.Lock()
	w.refused++
	recent := time.Since(w.noted[target]) < time.Minute
	source := w.held[target].Service
	if !recent {
		if len(w.noted) > 500 {
			clear(w.noted)
		}
		w.noted[target] = time.Now()
	}
	w.mu.Unlock()
	if recent {
		return
	}
	if source == "" {
		source = "Adresse bloquée"
		for i := range e.guards {
			if floWithin(e.guards[i].nets, target) {
				source = e.guards[i].name
				break
			}
		}
		if floWithin(floPublicDNS, target) {
			source = floBypass
		}
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.level.Load() >= floLevelNormal {
		e.addQueryLocked(floQuery{T: time.Now().Unix(), Name: target.String(), Type: port, Status: "blocked", Source: source})
	}
}

// inspect donne à l'appli de quoi vérifier elle-même chaque blocage.
type floInspection struct {
	Name   string `json:"name"`
	Domain string `json:"domain"`
	Addr   string `json:"addr"`
	Learn  bool   `json:"learn"`
}

func (e *floEngine) inspect() []floInspection {
	out := []floInspection{}
	e.wall.mu.Lock()
	defer e.wall.mu.Unlock()
	for i := range e.guards {
		g := &e.guards[i]
		if !g.active(time.Now()) {
			continue
		}
		item, at := floInspection{Name: g.name, Domain: g.domain, Learn: g.learn || len(g.nets) > 0}, int64(0)
		for a, h := range e.wall.held {
			if h.Service == g.name && a.Is4() && h.T >= at {
				item.Addr, at = a.String(), h.T
			}
		}
		out = append(out, item)
	}
	return out
}
