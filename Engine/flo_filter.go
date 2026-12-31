package main

// Configuration de dnscrypt-proxy, listes de blocage compactes, domaines exclus, journal, catalogue.

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"time"

	"codeberg.org/miekg/dns"
	"codeberg.org/miekg/dns/rdata"
	stamps "github.com/jedisct1/go-dnsstamps"
)

func floWriteConfig(cfg *floConfig) (string, error) {
	var b strings.Builder
	write := func(name string, lines []string) error {
		path := filepath.Join(cfg.Dir, name)
		return os.WriteFile(path, []byte(strings.Join(lines, "\n")+"\n"), 0o600)
	}
	blocked := floDomains(cfg.Blocked)
	days := []string{"sun", "mon", "tue", "wed", "thu", "fri", "sat"}
	var schedules strings.Builder
	for i, s := range cfg.Schedules {
		if len(s.Domains) == 0 || len(s.Days) == 0 {
			continue
		}
		name := "horaire" + strconv.Itoa(i)
		fmt.Fprintf(&schedules, "[schedules.%s]\n", name)
		for _, d := range s.Days {
			if d >= 0 && d < 7 {
				fmt.Fprintf(&schedules, "%s = [{after=%q, before=%q}]\n", days[d], s.From, s.To)
			}
		}
		for _, d := range floDomains(s.Domains) {
			blocked = append(blocked, d+" @"+name)
		}
	}
	cache := cfg.CacheSize
	fmt.Fprintf(&b, "listen_addresses = []\nmax_clients = 250\nipv4_servers = true\nipv6_servers = true\noffline_mode = true\n")
	fmt.Fprintf(&b, "netprobe_timeout = 0\nignore_system_dns = false\nbootstrap_resolvers = []\nlog_level = 5\n")
	// Une réponse vide ferait poser la question à iOS 27 par le réseau mobile, hors du tunnel.
	fmt.Fprintf(&b, "blocked_query_response = 'a:127.0.0.1,aaaa:::1'\n")
	fmt.Fprintf(&b, "timeout = %d\ndnscrypt_ephemeral_keys = %t\n", max(500, cfg.TimeoutMs), cfg.Ephemeral)
	fmt.Fprintf(&b, "block_ipv6 = %t\nblock_unqualified = %t\nblock_undelegated = %t\n", cfg.BlockIPv6, cfg.BlockUnqualified, cfg.BlockUndelegated)
	fmt.Fprintf(&b, "cache = %t\ncache_size = %d\n", cache > 0, max(1, cache))
	pairs := func(key, file string, list []floPair, check func(floPair) error) error {
		var lines []string
		for _, p := range list {
			if check(p) == nil {
				lines = append(lines, strings.TrimSpace(p.Name)+" "+strings.TrimSpace(p.Value))
			}
		}
		if len(lines) == 0 {
			return nil
		}
		fmt.Fprintf(&b, "%s = %q\n", key, file)
		return write(file, lines)
	}
	ipValue := func(p floPair) error {
		if strings.TrimSpace(p.Name) == "" || strings.ContainsAny(strings.TrimSpace(p.Name), " \t\n") || ParseIP(strings.TrimSpace(p.Value)) == nil {
			return errors.New("invalide")
		}
		return nil
	}
	if err := pairs("cloaking_rules", "cloaking.txt", cfg.Cloaks, ipValue); err != nil {
		return "", err
	}
	if err := pairs("forwarding_rules", "forwarding.txt", cfg.Forwards, ipValue); err != nil {
		return "", err
	}
	section := func(name, key, file string, lines []string) error {
		if len(lines) == 0 {
			return nil
		}
		fmt.Fprintf(&b, "[%s]\n%s = %q\n", name, key, file)
		return write(file, lines)
	}
	if err := section("blocked_names", "blocked_names_file", "blocked-names.txt", blocked); err != nil {
		return "", err
	}
	if err := section("allowed_names", "allowed_names_file", "allowed-names.txt", floDomains(cfg.Allowed)); err != nil {
		return "", err
	}
	var ips []string
	for _, ip := range cfg.BlockedIPs {
		ip = strings.TrimSpace(ip)
		if _, _, err := net.ParseCIDR(ip); err == nil || net.ParseIP(ip) != nil {
			ips = append(ips, ip)
		}
	}
	if err := section("blocked_ips", "blocked_ips_file", "blocked-ips.txt", ips); err != nil {
		return "", err
	}
	b.WriteString(schedules.String())
	return b.String(), nil
}

func floDomains(list []string) []string {
	var out []string
	for _, d := range list {
		d = strings.ToLower(strings.TrimSpace(d))
		if d != "" && !strings.ContainsAny(d, " \t\n@#") {
			out = append(out, d)
		}
	}
	return out
}

// --- Listes de blocage : 8 octets par domaine, pour tenir dans la mémoire de l'extension.

type floHashList struct {
	name   string
	hashes []uint64
}

func floHash(s string) uint64 {
	h := uint64(14695981039346656037)
	for i := 0; i < len(s); i++ {
		h = (h ^ uint64(s[i])) * 1099511628211
	}
	return h
}

func (l *floHashList) match(name string) bool {
	for {
		if _, ok := slices.BinarySearch(l.hashes, floHash(name)); ok {
			return true
		}
		i := strings.IndexByte(name, '.')
		if i < 0 {
			return false
		}
		name = name[i+1:]
		if !strings.Contains(name, ".") {
			return false
		}
	}
}

func floServiceList(s floService) floHashList {
	list := floHashList{name: s.Name}
	for _, d := range floDomains(s.Domains) {
		list.hashes = append(list.hashes, floHash(d))
	}
	slices.Sort(list.hashes)
	return list
}

// floLine accepte les formats « domaine », « *.domaine », « 0.0.0.0 domaine » et « ||domaine^ ».
func floLine(line string) string {
	line = strings.TrimSpace(line)
	if line == "" || line[0] == '#' || line[0] == '!' || line[0] == '[' || line[0] == '@' {
		return ""
	}
	if i := strings.IndexByte(line, '#'); i >= 0 {
		line = strings.TrimSpace(line[:i])
	}
	if fields := strings.Fields(line); len(fields) > 1 {
		if net.ParseIP(fields[0]) == nil {
			return ""
		}
		line = fields[1]
	}
	if rest, ok := strings.CutPrefix(line, "||"); ok {
		if line, ok = strings.CutSuffix(rest, "^"); !ok {
			return ""
		}
	}
	line = strings.ToLower(strings.TrimSuffix(strings.TrimPrefix(line, "*."), "."))
	if !strings.Contains(line, ".") || strings.ContainsAny(line, "/*$|^:") || net.ParseIP(line) != nil {
		return ""
	}
	return line
}

func floReadList(path, name string) (floHashList, error) {
	list := floHashList{name: name}
	f, err := os.Open(path)
	if err != nil {
		return list, err
	}
	defer f.Close()
	scanner := bufio.NewScanner(f)
	for scanner.Scan() {
		if d := floLine(scanner.Text()); d != "" {
			list.hashes = append(list.hashes, floHash(d))
		}
	}
	slices.Sort(list.hashes)
	list.hashes = slices.Clip(slices.Compact(list.hashes))
	return list, scanner.Err()
}

func (e *floEngine) listPath(l floList) string {
	return filepath.Join(e.cfg.Dir, fmt.Sprintf("liste-%016x.txt", floHash(l.URL)))
}

func (e *floEngine) loadLists() {
	var lists []floHashList
	for _, l := range e.cfg.Lists {
		if list, err := floReadList(e.listPath(l), l.Name); err == nil && len(list.hashes) > 0 {
			lists = append(lists, list)
		}
	}
	e.lists.Store(&lists)
}

func (e *floEngine) listLoop() {
	if len(e.cfg.Lists) == 0 {
		return
	}
	wait := 5 * time.Second
	for {
		select {
		case <-e.stop:
			return
		case <-time.After(wait):
		}
		wait = time.Hour
		updated := 0
		for _, l := range e.cfg.Lists {
			info, err := os.Stat(e.listPath(l))
			if err == nil && time.Since(info.ModTime()) < 24*time.Hour {
				continue
			}
			if err := e.download(l); err != nil {
				if info == nil {
					wait = time.Minute
				}
				e.event("Filtres", l.Name+" : échec du téléchargement", floReason(err))
				continue
			}
			updated++
		}
		if updated > 0 {
			e.loadLists()
			total := 0
			for _, l := range *e.lists.Load() {
				total += len(l.hashes)
			}
			e.event("Filtres", "Listes de blocage à jour", strconv.Itoa(total)+" domaines")
		}
	}
}

// download résout l'hôte de la liste avec nos propres serveurs, pas avec ceux de l'opérateur.
func (e *floEngine) download(l floList) error {
	transport := floTransport()
	defer transport.CloseIdleConnections()
	client := http.Client{Transport: transport, Timeout: 2 * time.Minute}
	resp, err := client.Get(l.URL)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	path := e.listPath(l)
	tmp, err := os.Create(path + ".tmp")
	if err != nil {
		return err
	}
	_, err = io.Copy(tmp, io.LimitReader(resp.Body, 40<<20))
	if closeErr := tmp.Close(); err == nil {
		err = closeErr
	}
	if err != nil {
		return err
	}
	list, err := floReadList(path+".tmp", l.Name)
	if err != nil {
		return err
	}
	if len(list.hashes) == 0 {
		return errors.New("aucun domaine dans cette liste")
	}
	return os.Rename(path+".tmp", path)
}

func floLookup(host string, rrType uint16) []netip.Addr {
	msg := dns.NewMsg(host+".", rrType)
	if msg == nil {
		return nil
	}
	msg.RecursionDesired = true
	msg.UDPSize = uint16(MaxDNSPacketSize)
	if msg.Pack() != nil {
		return nil
	}
	answer := dns.Msg{Data: floResolve(msg.Data)}
	if len(answer.Data) == 0 || answer.Unpack() != nil {
		return nil
	}
	return floAddrs(&answer)
}

// --- Plugins ajoutés à ceux de dnscrypt-proxy

type floPlugin struct{ e *floEngine }

func (floPlugin) Description() string { return "FloDNS" }
func (floPlugin) Init(*Proxy) error   { return nil }
func (floPlugin) Drop() error         { return nil }
func (floPlugin) Reload() error       { return nil }

type (
	floQueryPlugin    struct{ floPlugin }
	floResponsePlugin struct{ floPlugin }
	floLogPlugin      struct{ floPlugin }
)

func (floQueryPlugin) Name() string    { return "flo_query" }
func (floResponsePlugin) Name() string { return "flo_response" }
func (floLogPlugin) Name() string      { return "flo_log" }

func floInstallPlugins(e *floEngine) {
	g := &e.proxy.pluginsGlobals
	base := floPlugin{e}
	at := 0
	for i, p := range *g.queryPlugins {
		if p.Name() == "allow_name" {
			at = i + 1
		}
	}
	queries := slices.Insert(slices.Clone(*g.queryPlugins), at, Plugin(floQueryPlugin{base}))
	responses := slices.Insert(slices.Clone(*g.responsePlugins), 0, Plugin(floResponsePlugin{base}))
	loggers := append(slices.Clone(*g.loggingPlugins), Plugin(floLogPlugin{base}))
	g.queryPlugins, g.responsePlugins, g.loggingPlugins = &queries, &responses, &loggers
}

// guard rend le service bloqué en ce moment auquel ce nom appartient.
func (e *floEngine) guard(name string) *floGuard {
	now := time.Now()
	for i := range e.guards {
		if g := &e.guards[i]; g.match(name) && g.active(now) {
			return g
		}
	}
	return nil
}

func (e *floEngine) blockedBy(name string) string {
	if g := e.guard(name); g != nil {
		return g.name
	}
	if e.cfg.NoBypass && (slices.Contains(floCanaries, name) || floPublicDNSNames.match(name)) {
		return floBypass
	}
	lists := e.lists.Load()
	if lists == nil {
		return ""
	}
	for i := range *lists {
		if (*lists)[i].match(name) {
			return (*lists)[i].name
		}
	}
	return ""
}

func floReject(ps *PluginsState, source string) {
	ps.sessionData["flo_source"] = source
	ps.action = PluginsActionReject
	ps.returnCode = PluginsReturnCodeReject
}

func (p floQueryPlugin) Eval(ps *PluginsState, msg *dns.Msg) error {
	// Sans cela, iOS pourrait découvrir le serveur chiffré en amont et contourner FloDNS.
	if ps.qName == "resolver.arpa" || strings.HasSuffix(ps.qName, ".resolver.arpa") {
		ps.sessionData["flo_quiet"] = true
		ps.synthResponse = EmptyResponseFromMessage(msg)
		ps.action = PluginsActionSynth
		ps.returnCode = PluginsReturnCodeSynth
		return nil
	}
	if strings.HasSuffix(ps.qName, floProbeZone) {
		ps.sessionData["flo_quiet"] = true
		ps.synthResponse = EmptyResponseFromMessage(msg)
		if question := msg.Question[0]; dns.RRToType(question) == dns.TypeA {
			header := dns.Header{Name: question.Header().Name, Class: dns.ClassINET, TTL: 1}
			ps.synthResponse.Answer = []dns.RR{&dns.A{Hdr: header, A: rdata.A{Addr: netip.AddrFrom4([4]byte{198, 18, 0, 2})}}}
		}
		ps.action = PluginsActionSynth
		ps.returnCode = PluginsReturnCodeSynth
		return nil
	}
	p.e.mu.Lock()
	excluded := p.e.excluded
	p.e.mu.Unlock()
	for _, d := range excluded {
		if d = strings.ToLower(strings.Trim(d, ". ")); d != "" && (ps.qName == d || strings.HasSuffix(ps.qName, "."+d)) {
			ps.synthResponse = floSystemLookup(msg, ps.qName, ps.timeout)
			ps.sessionData["flo_source"] = "DNS du réseau"
			ps.action = PluginsActionSynth
			ps.returnCode = PluginsReturnCodeForward
			return nil
		}
	}
	if until := p.e.lifted(ps.qName); until > 0 {
		ps.sessionData["whitelisted"] = true // respecté aussi par les filtres de dnscrypt-proxy
		ps.sessionData["flo_until"] = until
	}
	if ps.sessionData["whitelisted"] != nil {
		return nil
	}
	source := p.e.blockedBy(ps.qName)
	if source == "" {
		return nil
	}
	floReject(ps, source)
	if slices.Contains(floCanaries, ps.qName) && source == floBypass {
		ps.synthResponse = EmptyResponseFromMessage(msg)
		ps.synthResponse.Rcode = dns.RcodeNameError
		ps.action = PluginsActionSynth
	} else if g := p.e.guard(ps.qName); g != nil && g.learn {
		p.e.wall.ask(ps.qName, g.name)
	}
	return nil
}

// floSystemLookup : dans l'extension, le résolveur système est celui du réseau physique.
func floSystemLookup(msg *dns.Msg, name string, timeout time.Duration) *dns.Msg {
	out := EmptyResponseFromMessage(msg)
	question := msg.Question[0]
	rrType := dns.RRToType(question)
	family := map[uint16]string{dns.TypeA: "ip4", dns.TypeAAAA: "ip6"}[rrType]
	if family == "" {
		return out
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	ips, err := net.DefaultResolver.LookupNetIP(ctx, family, name)
	if err != nil {
		var dnsErr *net.DNSError
		if errors.As(err, &dnsErr) && dnsErr.IsNotFound {
			out.Rcode = dns.RcodeNameError
		} else {
			out.Rcode = dns.RcodeServerFailure
		}
		return out
	}
	header := dns.Header{Name: question.Header().Name, Class: dns.ClassINET, TTL: 60}
	for _, ip := range ips {
		ip = ip.Unmap()
		if rrType == dns.TypeA {
			out.Answer = append(out.Answer, &dns.A{Hdr: header, A: rdata.A{Addr: ip}})
		} else {
			out.Answer = append(out.Answer, &dns.AAAA{Hdr: header, AAAA: rdata.AAAA{Addr: ip}})
		}
	}
	return out
}

func (p floResponsePlugin) Eval(ps *PluginsState, msg *dns.Msg) error {
	addrs := floAddrs(msg)
	ps.sessionData["flo_addrs"] = addrs
	if ps.sessionData["whitelisted"] != nil {
		until, _ := ps.sessionData["flo_until"].(int64)
		p.e.wall.release(p.e.guards, addrs, until)
		return nil
	}
	for _, rr := range msg.Answer {
		cname, ok := rr.(*dns.CNAME)
		if !ok {
			continue
		}
		target, err := NormalizeQName(cname.Target)
		if err != nil {
			continue
		}
		if source := p.e.blockedBy(target); source != "" {
			floReject(ps, source)
			if g := p.e.guard(target); g != nil && g.learn {
				p.e.wall.hold(g.name, addrs)
			}
			return nil
		}
	}
	if p.e.cfg.Rebind && !floLocalName(ps.qName) && slices.ContainsFunc(addrs, floLocalAddr) {
		floReject(ps, "Adresse locale dans une réponse publique")
		return nil
	}
	p.e.wall.release(p.e.guards, addrs, 0)
	return nil
}

func floLocalAddr(a netip.Addr) bool {
	return a.IsPrivate() || a.IsLoopback() || a.IsLinkLocalUnicast() || a.IsUnspecified()
}

func floLocalName(name string) bool {
	return !strings.Contains(name, ".") || slices.ContainsFunc([]string{".lan", ".local", ".home", ".internal", ".home.arpa", ".in-addr.arpa", ".ip6.arpa"},
		func(suffix string) bool { return strings.HasSuffix(name, suffix) })
}

func (p floLogPlugin) Eval(ps *PluginsState, msg *dns.Msg) error {
	if ps.sessionData["flo_quiet"] != nil {
		return nil
	}
	e := p.e
	e.touch()
	// Un nom est demandé en IPv4, IPv6 et HTTPS à la fois : seule la demande IPv4 compte.
	if len(msg.Question) > 0 && dns.RRToType(msg.Question[0]) == dns.TypeA {
		addrs, _ := ps.sessionData["flo_addrs"].([]netip.Addr)
		if ps.cacheHit && ps.synthResponse != nil {
			addrs = floAddrs(ps.synthResponse)
		}
		e.spot(ps.qName, addrs, ps.returnCode == PluginsReturnCodeReject)
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	e.total++
	q := floQuery{T: time.Now().Unix(), Name: ps.qName, Status: "ok", Source: ps.serverName, Ms: ps.requestEnd.Sub(ps.requestStart).Milliseconds()}
	source, _ := ps.sessionData["flo_source"].(string)
	switch {
	case ps.returnCode == PluginsReturnCodeReject:
		e.blocked++
		q.Status, q.Source = "blocked", "Règle personnelle"
	case ps.cacheHit:
		e.cached++
		q.Status, q.Source = "cache", "Réponse en mémoire"
	case ps.returnCode == PluginsReturnCodeCloak:
		q.Source = "Redirection"
	case ps.returnCode == PluginsReturnCodeSynth:
		q.Source = "Réponse locale"
	case ps.returnCode == PluginsReturnCodeForward:
		q.Source = "Domaine transféré"
	case ps.returnCode == PluginsReturnCodeNetworkError, ps.returnCode == PluginsReturnCodeServerTimeout,
		ps.returnCode == PluginsReturnCodeNotReady, ps.returnCode == PluginsReturnCodeParseError, ps.returnCode == PluginsReturnCodeServFail:
		q.Status = "error"
	}
	if source != "" {
		q.Source = source
	}
	if q.Status == "blocked" {
		e.addRecentLocked(q.Name, q.Source)
	}
	e.stats.count(q.Status, q.Name, e.cfg.BlockStats)
	level := e.level.Load()
	if level < floLevelNormal || level < floLevelDetailed && q.Status != "blocked" && q.Status != "error" {
		return nil
	}
	if len(msg.Question) > 0 {
		q.Type = dns.TypeToString[dns.RRToType(msg.Question[0])]
	}
	e.addQueryLocked(q)
	return nil
}

// --- Catalogue dnscrypt-resolvers et liens sdns://

type floEntry struct {
	Name   string   `json:"name"`
	Desc   string   `json:"desc"`
	Stamps []string `json:"stamps"`
}

func floParseCatalogue(path string) []floEntry {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil
	}
	var out []floEntry
	for _, block := range strings.Split(string(raw), "\n## ")[1:] {
		lines := strings.Split(block, "\n")
		entry := floEntry{Name: strings.TrimSpace(lines[0])}
		var desc []string
		for _, line := range lines[1:] {
			line = strings.TrimSpace(line)
			if strings.HasPrefix(line, "sdns://") {
				entry.Stamps = append(entry.Stamps, line)
			} else if line != "" {
				desc = append(desc, line)
			}
		}
		entry.Desc = strings.Join(desc, " ")
		if len(entry.Stamps) > 0 {
			out = append(out, entry)
		}
	}
	return out
}

type floCatalogueEntry struct {
	floServer
	Desc     string `json:"desc"`
	NoFilter bool   `json:"nofilter"`
}

func floCatalogue(path string) []floCatalogueEntry {
	out := []floCatalogueEntry{}
	for _, entry := range floParseCatalogue(path) {
		if strings.HasSuffix(entry.Name, "-ipv6") {
			continue
		}
		var merged *floCatalogueEntry
		for _, raw := range entry.Stamps {
			s, err := floServerFromStamp(raw)
			if err != nil {
				continue
			}
			if merged == nil {
				merged = &floCatalogueEntry{floServer: *s, Desc: entry.Desc}
				merged.Name = entry.Name
				if stamp, err := stamps.NewServerStampFromString(raw); err == nil {
					merged.NoFilter = stamp.Props&stamps.ServerInformalPropertyNoFilter != 0
				}
			} else if s.Proto == "DoH" && s.URL == merged.URL {
				merged.IPs = append(merged.IPs, s.IPs...)
			}
		}
		if merged != nil {
			out = append(out, *merged)
		}
	}
	return out
}

func floServerFromStamp(raw string) (*floServer, error) {
	raw = strings.TrimSpace(raw)
	stamp, err := stamps.NewServerStampFromString(raw)
	if err != nil {
		return nil, errors.New("lien sdns:// invalide")
	}
	s := &floServer{
		Stamp:  raw,
		DNSSEC: stamp.Props&stamps.ServerInformalPropertyDNSSEC != 0,
		NoLog:  stamp.Props&stamps.ServerInformalPropertyNoLog != 0,
	}
	host, port := ExtractHostAndPort(stamp.ProviderName, 0)
	ip, ipPort := ExtractHostAndPort(stamp.ServerAddrStr, 0)
	if port == 0 {
		port = ipPort
	}
	if parsed := ParseIP(ip); parsed != nil {
		s.IPs = []string{parsed.String()}
	}
	switch stamp.Proto {
	case stamps.StampProtoTypeDNSCrypt:
		s.Proto, s.Name = "DNSCrypt", strings.TrimPrefix(stamp.ProviderName, "2.dnscrypt-cert.")
	case stamps.StampProtoTypeODoHTarget:
		s.Proto, s.Name = "ODoH", host
	case stamps.StampProtoTypeDoH:
		if len(stamp.Hashes) > 0 && ParseIP(host) != nil {
			return nil, errors.New("serveur DoH sans nom de domaine, non pris en charge")
		}
		s.Proto, s.Name = "DoH", host
		u := url.URL{Scheme: "https", Host: host, Path: stamp.Path}
		if port != 0 && port != 443 {
			u.Host = net.JoinHostPort(host, strconv.Itoa(port))
			s.Port = port
		}
		s.URL = u.String()
	case stamps.StampProtoTypeTLS, stamps.StampProtoTypeDoQ:
		s.Proto, s.Name, s.Host, s.Port = "DoT", host, host, port
		if stamp.Proto == stamps.StampProtoTypeDoQ {
			s.Proto = "DoQ"
		}
	default:
		return nil, errors.New("ce lien décrit un relais, pas un serveur")
	}
	return s, nil
}
