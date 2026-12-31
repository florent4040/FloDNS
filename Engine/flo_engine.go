package main

// FloDNS : couche ajoutée à dnscrypt-proxy (priorité entre serveurs, bascule, état, journal).

import (
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"runtime/debug"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"codeberg.org/miekg/dns"
	"github.com/VividCortex/ewma"
	"github.com/jedisct1/dlog"
	stamps "github.com/jedisct1/go-dnsstamps"
)

type floServer struct {
	ID     string   `json:"id"`
	Name   string   `json:"name"`
	Proto  string   `json:"proto"`
	URL    string   `json:"url"`
	Host   string   `json:"host"`
	IPs    []string `json:"ips"`
	Port   int      `json:"port"`
	Stamp  string   `json:"stamp"`
	DNSSEC bool     `json:"dnssec"`
	NoLog  bool     `json:"nolog"`

	MobileProto string `json:"mobileProto"` // protocole préféré en réseau mobile, vide = le même

	IPMode     string `json:"ipMode"`     // v4, v6, v4first, v6first, vide = toutes
	Network    string `json:"network"`    // wifi, cellular, vide = tous
	TimeoutMs  int    `json:"timeoutMs"`  // 0 = réglage général
	Get        bool   `json:"get"`        // DoH en GET au lieu de POST
	NoFallback bool   `json:"noFallback"` // DoH3 sans repli en DoH
	TLS13      bool   `json:"tls13"`
}

type floRule struct {
	Name     string   `json:"name"`
	Iface    string   `json:"iface"`
	SSIDs    []string `json:"ssids"`
	Excluded []string `json:"excluded"`
}

type floList struct {
	Name string `json:"name"`
	URL  string `json:"url"`
}

type floService struct {
	Name    string   `json:"name"`
	Domains []string `json:"domains"`
	Learn   bool     `json:"learn"` // bloque aussi les adresses de ces noms
	Nets    []string `json:"nets"`  // réseaux propres au service
	Seeds   []string `json:"seeds"` // noms dont les adresses sont apprises d'avance
	Spare   []string `json:"spare"` // noms à garder joignables dans ces réseaux
}

type floPair struct {
	Name  string `json:"name"`
	Value string `json:"value"`
}

type floSchedule struct {
	Days    []int    `json:"days"` // 0 = dimanche
	From    string   `json:"from"`
	To      string   `json:"to"`
	Domains []string `json:"domains"`

	Services []floService `json:"services"`
}

type floConfig struct {
	Dir              string        `json:"dir"`
	Relays           []string      `json:"relays"` // fichiers relays.md et odoh-relays.md
	Servers          []floServer   `json:"servers"`
	TimeoutMs        int           `json:"timeoutMs"`
	Tries            int           `json:"tries"`
	ReturnToFirst    bool          `json:"returnToFirst"`
	Reopen           bool          `json:"reopen"`
	Anonymize        bool          `json:"anonymize"`
	Ephemeral        bool          `json:"ephemeral"`
	CacheSize        int           `json:"cacheSize"`
	Lists            []floList     `json:"lists"`
	Services         []floService  `json:"services"`
	BlockStats       bool          `json:"blockStats"`
	Notify           bool          `json:"notify"`
	UpdateHours      int           `json:"updateHours"` // 0 = jamais
	Blocked          []string      `json:"blocked"`
	Allowed          []string      `json:"allowed"`
	BlockedIPs       []string      `json:"blockedIPs"`
	Cloaks           []floPair     `json:"cloaks"`
	Forwards         []floPair     `json:"forwards"`
	Schedules        []floSchedule `json:"schedules"`
	BlockIPv6        bool          `json:"blockIPv6"`
	BlockUnqualified bool          `json:"blockUnqualified"`
	BlockUndelegated bool          `json:"blockUndelegated"`
	Rules            []floRule     `json:"rules"`
	LogLevel         int           `json:"logLevel"` // voir floLevel*
	KeepDays         int           `json:"keepDays"`
	Radar            bool          `json:"radar"`
	Lands            string        `json:"lands"` // fichier des pays
	MaxQueries       int           `json:"maxQueries"`
	KeepQueries      bool          `json:"keepQueries"` // écrit aussi les requêtes sur le disque
	NoBypass         bool          `json:"noBypass"`    // bloque les DNS publics et le Relais privé
	Full             bool          `json:"full"`        // coupe-circuit : tout le trafic passe par le moteur
	Known            []string      `json:"known"`       // adresses de tous les serveurs de l'utilisateur, jamais bloquées
	Rebind           bool          `json:"rebind"`      // refuse une adresse locale dans une réponse publique
	FallbackSystem   bool          `json:"fallbackSystem"`
	Port             int           `json:"port"`
	Token            string        `json:"token"`
	TZOffset         int           `json:"tzOffset"` // Go ne connaît pas le fuseau d'iOS
}

type floUpstream interface {
	exchange(query []byte, timeout time.Duration) ([]byte, error)
	reset()
}

type floState struct {
	floServer
	stamp     stamps.ServerStamp
	own       floUpstream // DoH, DoH3, DoT, DoQ
	alt       floServer   // le même serveur avec son protocole en réseau mobile
	cell      floUpstream
	onCell    atomic.Bool
	skip      bool // réservé à un autre réseau, protégé par floEngine.mu
	note      func(proto string, start time.Time, err error)
	pick      *ServerInfo // présenté à dnscrypt-proxy pendant le traitement
	prepMu    sync.Mutex
	info      *ServerInfo
	fetchedAt time.Time
	down      bool
	okProbes  int
	rtt       float64
}

type floEvent struct {
	T      int64  `json:"t"`
	Kind   string `json:"kind"`
	Title  string `json:"title"`
	Detail string `json:"detail"`
}

type floQuery struct {
	T      int64  `json:"t"`
	Name   string `json:"name"`
	Type   string `json:"type"`
	Source string `json:"source"`
	Status string `json:"status"` // ok, cache, blocked, error
	Ms     int64  `json:"ms"`
}

type floSample struct {
	T      int64  `json:"t"`
	Ms     int64  `json:"ms"`
	Server string `json:"server"`
	n      int64
}

type floEngine struct {
	cfg          floConfig
	proxy        *Proxy
	servers      []*floState
	timeout      time.Duration
	probeEvery   time.Duration
	mu           sync.Mutex
	current      int
	checkMu      sync.Mutex
	checkedAt    time.Time
	alive        bool
	announce     bool // un relais a eu lieu, première réponse à annoncer
	allDown      bool
	allDownAt    time.Time
	online       bool
	iface        string
	ssid         string
	rule         string
	excluded     []string
	started      time.Time
	lastQuery    time.Time
	lastRebuild  time.Time
	total        int64
	cached       int64
	blocked      int64
	events       []floEvent
	details      []floEvent // niveau débogage, en mémoire seulement
	level        atomic.Int32
	queries      []floQuery
	samples      []floSample
	lists        atomic.Pointer[[]floHashList]
	guards       []floGuard
	wall         *floWall
	full         *floNet // nil sans coupe-circuit
	known        []netip.Addr
	personal     floHashList
	spans        []floSpan
	turnKind     string
	turnWhy      string
	fresh        bool // aucune période ouverte depuis le démarrage
	seq          int64
	savedSeq     int64
	historySaved time.Time
	queriesSaved time.Time
	stats        *floStats
	recent       []floRecent
	radar        *floRadar // nil si éteint
	lands        *floLands
	touched      atomic.Int64 // dernière requête, réponses en mémoire comprises
	wakes        [3]chan struct{}
	lift         floLift
	incident     time.Time // début de la panne ou du relais en cours
	alerted      bool
	update       floUpdate
	stop         chan struct{}
}

// Niveaux du journal, chacun ajoute au précédent.
const (
	floLevelNone     = iota
	floLevelMajor    // pannes, relais, retours, erreurs
	floLevelNormal   // réseau, protocole, filtres, mises à jour, requêtes bloquées ou échouées
	floLevelDetailed // toutes les requêtes
	floLevelDebug    // chaque essai et chaque contrôle
)

var flo atomic.Pointer[floEngine]

var (
	floInit      sync.Once
	floTestMu    sync.Mutex
	floTestEvery = 15 * time.Second // essai des serveurs en panne
	floQuiet     = 2 * time.Minute  // sans requête, les boucles s'endorment
	floRetry     = 5 * time.Second  // pause entre deux tentatives quand plus rien ne répond
)

const (
	floMaxQueries = 5000
	floMaxDetails = 500
	floMaxEvents  = 400
	floSampleStep = 20
	floSampleKeep = 1800
)

func floFlags(config string) *ConfigFlags {
	empty, no, zero := "", false, 0
	return &ConfigFlags{
		Resolve: &empty, List: &no, ListAll: &no, IncludeRelays: &no, JSONOutput: &no, Check: &no,
		ConfigFile: &config, Child: &no, NetprobeTimeoutOverride: &zero, ShowCerts: &no,
	}
}

func floNewProxy(cfg *floConfig) (*Proxy, error) {
	floInit.Do(func() {
		time.Local = time.FixedZone("local", cfg.TZOffset)
		dlog.Init("flodns", dlog.SeverityError, "DAEMON")
		runtime.MemProfileRate = 0
	})
	if err := os.MkdirAll(cfg.Dir, 0o700); err != nil {
		return nil, err
	}
	if err := os.Chdir(cfg.Dir); err != nil {
		return nil, err
	}
	path := filepath.Join(cfg.Dir, "dnscrypt-proxy.toml")
	toml, err := floWriteConfig(cfg)
	if err != nil {
		return nil, err
	}
	if err := os.WriteFile(path, []byte(toml), 0o600); err != nil {
		return nil, err
	}
	proxy := NewProxy()
	if err := ConfigLoad(proxy, floFlags(path)); err != nil {
		return nil, err
	}
	return proxy, nil
}

func floNewState(proxy *Proxy, s floServer, timeout time.Duration) (*floState, error) {
	st := &floState{floServer: s}
	proto := stamps.StampProtoTypeTLS
	switch s.Proto {
	case "DoT", "DoQ", "DoH", "DoH3":
		own, err := st.upstream(&st.floServer)
		if err != nil {
			return nil, err
		}
		st.own = own
		if alt, ok := s.mobile(); ok {
			st.alt = alt
			if st.cell, err = st.upstream(&st.alt); err != nil {
				return nil, err
			}
		}
	case "DNSCrypt", "ODoH":
		stamp, err := stamps.NewServerStampFromString(strings.TrimSpace(s.Stamp))
		if err != nil {
			return nil, err
		}
		if stamp.Proto != stamps.StampProtoTypeDNSCrypt && stamp.Proto != stamps.StampProtoTypeODoHTarget {
			return nil, errors.New("ce lien ne décrit pas un serveur " + s.Proto)
		}
		st.stamp, proto = stamp, stamp.Proto
	default:
		return nil, errors.New("protocole inconnu : " + s.Proto)
	}
	st.pick = &ServerInfo{Proto: proto, Name: s.ID, Timeout: timeout, rtt: ewma.NewMovingAverage(RTTEwmaDecay)}
	return st, nil
}

// mobile rend le serveur avec son protocole en réseau mobile, s'il en a un autre.
func (s floServer) mobile() (floServer, bool) {
	proto := s.MobileProto
	usesURL, wasURL := strings.HasPrefix(proto, "DoH"), strings.HasPrefix(s.Proto, "DoH")
	if proto == "" || proto == s.Proto || !slices.Contains([]string{"DoH", "DoH3", "DoT", "DoQ"}, proto) {
		return s, false
	}
	s.Proto = proto
	if usesURL == wasURL {
		return s, true
	}
	s.Port = 0
	if usesURL {
		s.URL = "https://" + s.Host + "/dns-query"
	} else if u, err := url.Parse(s.URL); err == nil {
		s.Host = u.Hostname()
	}
	return s, true
}

func (st *floState) upstream(s *floServer) (floUpstream, error) {
	switch s.Proto {
	case "DoT":
		return &floDoT{server: s}, nil
	case "DoQ":
		return &floDoQ{server: s}, nil
	}
	if u, err := url.Parse(s.URL); err != nil || u.Host == "" || u.Scheme != "https" {
		return nil, fmt.Errorf("URL invalide : %s", s.URL)
	}
	note := func(proto string, start time.Time, err error) {
		if st.note != nil {
			st.note(proto, start, err)
		}
	}
	doh := &floDoH{server: s, h3: s.Proto == "DoH3", note: note}
	if doh.h3 && !s.NoFallback {
		doh.tcp = &floDoH{server: s, note: note}
	}
	return doh, nil
}

// limit rend le délai propre au serveur, ou le délai général.
func (st *floState) limit(general time.Duration) time.Duration {
	if st.TimeoutMs > 0 {
		return max(500*time.Millisecond, time.Duration(st.TimeoutMs)*time.Millisecond)
	}
	return general
}

// up rend la connexion à utiliser sur le réseau en cours, nil pour DNSCrypt et ODoH.
func (st *floState) up() floUpstream {
	if st.cell != nil && st.onCell.Load() {
		return st.cell
	}
	return st.own
}

func (st *floState) proto() string {
	if st.cell != nil && st.onCell.Load() {
		return st.alt.Proto
	}
	return st.Proto
}

// dohs rend les connexions DoH et DoH3 du serveur, tous réseaux confondus.
func (st *floState) dohs() []*floDoH {
	var out []*floDoH
	for _, u := range []floUpstream{st.own, st.cell} {
		if doh, ok := u.(*floDoH); ok {
			out = append(out, doh)
		}
	}
	return out
}

// prepare récupère le certificat DNSCrypt ou la configuration ODoH à la première utilisation, puis toutes les 3 heures.
func (st *floState) prepare(proxy *Proxy) (*ServerInfo, error) {
	st.prepMu.Lock()
	defer st.prepMu.Unlock()
	if st.info != nil && (st.fetchedAt.IsZero() || time.Since(st.fetchedAt) < 3*time.Hour) {
		return st.info, nil
	}
	proxy.serversInfo.registerServer(st.ID, st.stamp)
	if err := proxy.serversInfo.refreshServer(proxy, st.ID, st.stamp); err != nil {
		if st.info != nil {
			return st.info, nil
		}
		return nil, err
	}
	proxy.serversInfo.RLock()
	defer proxy.serversInfo.RUnlock()
	for _, info := range proxy.serversInfo.inner {
		if info.Name == st.ID {
			info.Timeout = st.limit(info.Timeout)
			st.info, st.fetchedAt = info, time.Now()
			return info, nil
		}
	}
	return nil, errors.New("serveur indisponible")
}

func (st *floState) exchange(proxy *Proxy, ps *PluginsState, query []byte, timeout time.Duration) ([]byte, error) {
	q := append(make([]byte, 0, len(query)+64), query...)
	start := time.Now()
	if up := st.up(); up != nil {
		q = floPad(q)
		id := TransactionID(q)
		SetTransactionID(q, 0)
		response, err := up.exchange(q, timeout)
		if _, counted := up.(*floDoH); !counted && st.note != nil {
			st.note(st.proto(), start, err)
		}
		if err != nil {
			return nil, err
		}
		if len(response) < MinDNSPacketSize || len(response) > MaxDNSPacketSize {
			return nil, errors.New("réponse invalide")
		}
		SetTransactionID(response, id)
		return response, nil
	}
	info, err := st.prepare(proxy)
	if err != nil {
		return nil, err
	}
	response, err := handleDNSExchange(proxy, info, ps, q, proxy.xTransport.mainProto)
	if st.note != nil {
		st.note(st.Proto, start, err)
	}
	return response, err
}

func floStart(raw []byte) error {
	var cfg floConfig
	if err := json.Unmarshal(raw, &cfg); err != nil {
		return err
	}
	if len(cfg.Servers) == 0 {
		return errors.New("aucun serveur actif")
	}
	debug.SetGCPercent(30)
	debug.SetMemoryLimit(32 << 20)
	proxy, err := floNewProxy(&cfg)
	if err != nil {
		return err
	}
	if old := flo.Load(); old != nil {
		old.stats.save(true)
		if old.radar != nil {
			old.radar.save(true)
		}
	}
	e := &floEngine{
		cfg: cfg, proxy: proxy, timeout: proxy.timeout, probeEvery: floTestEvery,
		online: true, started: time.Now(), stop: make(chan struct{}), stats: floLoadStats(cfg.Dir),
		wall: floLoadWall(cfg.Dir), fresh: true, historySaved: time.Now(), queriesSaved: time.Now(),
	}
	e.cfg.NoBypass = cfg.NoBypass || cfg.Full
	e.cfg.FallbackSystem = cfg.FallbackSystem && !cfg.Full
	for _, ip := range cfg.Known {
		if a, err := netip.ParseAddr(ip); err == nil {
			e.known = append(e.known, a)
		}
	}
	for _, s := range cfg.Servers {
		for _, p := range floPrefixes(s.IPs) {
			e.known = append(e.known, p.Addr())
		}
	}
	e.personal = floServiceList(floService{Domains: cfg.Blocked})
	if !cfg.BlockStats {
		e.stats.dropNames()
	}
	e.lands = floLandsAt(cfg.Lands)
	if cfg.Radar {
		e.radar = floLoadRadar(cfg.Dir)
	}
	for i := range e.wakes {
		e.wakes[i] = make(chan struct{}, 1)
	}
	for _, s := range cfg.Services {
		e.guards = append(e.guards, floNewGuard(s, nil))
	}
	for i := range cfg.Schedules {
		for _, s := range cfg.Schedules[i].Services {
			e.guards = append(e.guards, floNewGuard(s, &cfg.Schedules[i]))
		}
	}
	e.level.Store(int32(e.loadLevel()))
	e.loadLift()
	e.loadUpdate()
	for _, s := range cfg.Servers {
		st, err := floNewState(proxy, s, proxy.timeout)
		if err != nil {
			e.event("Erreur", s.Name+" est ignoré", err.Error())
			continue
		}
		st.note = func(proto string, start time.Time, err error) { e.note(st.ID, proto, start, err) }
		for _, doh := range st.dohs() {
			doh.onSwitch = func(err error, next time.Duration) {
				if err == nil {
					e.turn("proto", "DoH3 répond de nouveau")
					e.event("Protocole", st.Name+" repasse en DoH3", "DoH3 répond de nouveau")
					return
				}
				e.turn("proto", "DoH3 ne passe pas : "+floReason(err))
				e.event("Protocole", st.Name+" continue en DoH",
					fmt.Sprintf("DoH3 ne passe pas : %s. Nouvel essai dans %d min", floReason(err), int(next.Minutes())))
			}
		}
		e.servers = append(e.servers, st)
	}
	if len(e.servers) == 0 {
		return errors.New("aucun serveur utilisable")
	}
	floRegisterRelays(proxy, &cfg)
	if err := proxy.InitPluginsGlobals(); err != nil {
		return err
	}
	floInstallPlugins(e)
	e.loadEvents()
	e.loadQueries()
	e.loadHistory()
	e.dropLists()
	e.loadLists()
	e.routes()
	if cfg.Full {
		if e.full, err = floNewNet(e); err != nil {
			return err
		}
	}
	if old := flo.Swap(e); old != nil {
		close(old.stop)
		if old.full != nil {
			old.full.close()
		}
	}
	proxy.StartProxy()
	go e.recoverLoop()
	go e.listLoop()
	go e.updateLoop()
	go e.learnLoop()
	go e.wallLoop()
	go e.serve()
	e.wall.changed()
	return nil
}

func floStop() {
	if e := flo.Swap(nil); e != nil {
		close(e.stop)
		if e.full != nil {
			e.full.close()
		}
		e.saveEvents()
		e.saveQueries(true)
		e.stats.save(true)
		if e.radar != nil {
			e.radar.save(true)
		}
		e.wall.save()
		e.mu.Lock()
		e.closeHistoryLocked()
		e.mu.Unlock()
		e.saveHistory(true)
	}
}

func floRegisterRelays(proxy *Proxy, cfg *floConfig) {
	routes := map[string][]string{}
	for _, s := range cfg.Servers {
		if s.Proto == "ODoH" || (s.Proto == "DNSCrypt" && cfg.Anonymize) {
			routes[s.ID] = []string{"*"}
		}
	}
	if len(routes) == 0 {
		return
	}
	for _, path := range cfg.Relays {
		for _, entry := range floParseCatalogue(path) {
			for _, raw := range entry.Stamps {
				stamp, err := stamps.NewServerStampFromString(raw)
				if err != nil || strings.HasPrefix(stamp.ServerAddrStr, "[") {
					continue
				}
				if stamp.Proto == stamps.StampProtoTypeDNSCryptRelay || stamp.Proto == stamps.StampProtoTypeODoHRelay {
					proxy.serversInfo.registerRelay(entry.Name, stamp)
				}
			}
		}
	}
	proxy.routes = &routes
}

// Appelé à la place de serversInfo.getOne() (voir patch.sh).
func floPick(proxy *Proxy) *ServerInfo {
	e := flo.Load()
	if e == nil || e.proxy != proxy {
		return proxy.serversInfo.getOne()
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.servers[e.current].pick
}

// Appelé à la place de handleDNSExchange() (voir patch.sh).
func floExchange(proxy *Proxy, serverInfo *ServerInfo, ps *PluginsState, query []byte, proto string) ([]byte, error) {
	e := flo.Load()
	if e == nil || e.proxy != proxy {
		return handleDNSExchange(proxy, serverInfo, ps, query, proto)
	}
	e.mu.Lock()
	e.lastQuery = time.Now()
	e.mu.Unlock()
	stale, hasStale := ps.sessionData["stale"]
	delete(ps.sessionData, "stale")
	ps.sessionData["flo_quiet"] = true
	lastErr := errors.New("aucun serveur ne répond")
	// Un seul serveur sert à la fois. On ne passe au suivant qu'après une panne confirmée.
	for left := 2 * len(e.servers); left > 0; left-- {
		i, ok := e.active()
		if !ok {
			break
		}
		st := e.servers[i]
		start := time.Now()
		response, err := e.ask(i, st, ps, query, start)
		if err == nil {
			delete(ps.sessionData, "flo_quiet")
			ps.returnCode = PluginsReturnCodePass
			ps.serverName = st.Name
			e.success(i, time.Since(start))
			return response, nil
		}
		lastErr = err
		if e.check(i, start) {
			// Le serveur est vivant : la connexion était morte ou ce nom est lent. Un dernier essai, sans basculer.
			left = min(left, 2)
		}
	}
	delete(ps.sessionData, "flo_quiet")
	if hasStale {
		ps.sessionData["stale"] = stale
		if response, ok := serveStale(ps); ok {
			return response, nil
		}
	}
	ps.serverName = "-"
	if e.cfg.FallbackSystem {
		if msg := floSystemLookup(ps.questionMsg, ps.qName, e.timeout); msg.Rcode != dns.RcodeServerFailure && msg.Pack() == nil {
			ps.sessionData["flo_source"] = "DNS de l'opérateur"
			return msg.Data, nil
		}
	}
	if lastErr == nil {
		lastErr = errors.New("aucun serveur ne répond")
	}
	ps.returnCode = PluginsReturnCodeNetworkError
	ps.ApplyLoggingPlugins(&proxy.pluginsGlobals)
	return nil, lastErr
}

// ask interroge un serveur. Sans réponse à mi-délai, le serveur est contrôlé sur une connexion neuve ; s'il est vivant,
// l'ancienne connexion était morte et la question repart aussitôt.
func (e *floEngine) ask(i int, st *floState, ps *PluginsState, query []byte, start time.Time) ([]byte, error) {
	timeout := st.limit(e.timeout)
	if st.up() == nil {
		suspicion := time.AfterFunc(timeout/2, func() { e.check(i, start) })
		defer suspicion.Stop()
		return st.exchange(e.proxy, ps, query, timeout)
	}
	type result struct {
		response []byte
		err      error
	}
	results := make(chan result, 2)
	send := func() {
		response, err := st.exchange(e.proxy, ps, query, timeout)
		results <- result{response, err}
	}
	go send()
	suspicion := time.NewTimer(timeout / 2)
	defer suspicion.Stop()
	select {
	case r := <-results:
		return r.response, r.err
	case <-suspicion.C:
	}
	if !e.check(i, start) {
		select {
		case r := <-results:
			return r.response, r.err
		default:
			return nil, os.ErrDeadlineExceeded
		}
	}
	go send()
	r := <-results
	if r.err != nil {
		r = <-results
	}
	return r.response, r.err
}

// active rend le serveur en service, ou false s'il faut patienter (hors ligne, ou plus rien ne répond).
func (e *floEngine) active() (int, bool) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if !e.online || e.allDown && time.Since(e.allDownAt) < floRetry {
		return 0, false
	}
	return e.current, true
}

// check dit si le serveur en service répond encore, sur une connexion neuve. S'il est muet alors qu'un autre
// répond, cet autre prend le relais. Si personne ne répond, c'est le réseau : rien ne bascule.
func (e *floEngine) check(i int, since time.Time) bool {
	e.checkMu.Lock()
	defer e.checkMu.Unlock()
	e.mu.Lock()
	replaced := i != e.current || !e.online
	skip := make([]bool, len(e.servers))
	for j, st := range e.servers {
		skip[j] = st.skip
	}
	e.mu.Unlock()
	if replaced {
		return false
	}
	if e.checkedAt.After(since) {
		return e.alive
	}
	e.detail("Contrôle de "+e.servers[i].Name, "Pas de réponse à mi-délai, connexions rouvertes")
	e.rebuild(time.Second)
	limit := e.servers[i].limit(e.timeout)
	wait := max(time.Second, limit*2/3) // ouvrir une connexion demande trois allers-retours, lents en 4G faible
	var err error
	for range max(1, e.cfg.Tries) - 1 {
		if _, err = floProbe(e.proxy, e.servers[i], wait); err == nil {
			break
		}
	}
	errs := make([]error, len(e.servers))
	if err != nil || e.cfg.Tries < 2 {
		var wg sync.WaitGroup
		for j, st := range e.servers {
			if skip[j] {
				errs[j] = errFloSkipped
				continue
			}
			wg.Go(func() { _, errs[j] = floProbe(e.proxy, st, max(wait, st.limit(e.timeout)*2/3)) })
		}
		wg.Wait()
		err = errs[i]
		if err != nil && slices.Contains(errs, nil) {
			// Le réseau marche : dernière chance avant de basculer.
			_, err = floProbe(e.proxy, e.servers[i], max(time.Second, limit/2))
			errs[i] = err
		}
	}
	e.checkedAt, e.alive = time.Now(), err == nil
	if err == nil {
		e.detail(e.servers[i].Name+" est vivant", "La requête était lente ou la connexion morte")
	} else {
		e.detail(e.servers[i].Name+" est muet", floReason(err))
	}
	if err != nil {
		e.failed(i, errs)
	}
	return e.alive
}

var errFloSkipped = errors.New("réservé à un autre réseau")

// firstLocked rend le premier serveur utilisable sur ce réseau.
func (e *floEngine) firstLocked() int {
	return max(0, slices.IndexFunc(e.servers, func(st *floState) bool { return !st.skip }))
}

// placeLocked applique les réseaux choisis pour chaque serveur. Si aucun ne convient, tous restent utilisables.
func (e *floEngine) placeLocked(iface string) {
	fits := func(st *floState) bool {
		return st.Network == "" || iface != "wifi" && iface != "cellular" || st.Network == iface
	}
	none := !slices.ContainsFunc(e.servers, fits)
	best := -1
	for i, st := range e.servers {
		st.skip = !none && !fits(st)
		if st.skip {
			st.down, st.okProbes = false, 0
		} else if best < 0 && !st.down {
			best = i
		}
	}
	if best < 0 {
		best = e.firstLocked()
	}
	if best != e.current && (e.servers[e.current].skip || e.cfg.ReturnToFirst && best < e.current) {
		e.current, e.announce, e.incident, e.alerted = best, false, time.Time{}, false
	}
}

func (e *floEngine) success(i int, elapsed time.Duration) {
	ms := max(1, elapsed.Milliseconds())
	e.mu.Lock()
	defer e.mu.Unlock()
	st := e.servers[i]
	if st.rtt == 0 {
		st.rtt = float64(ms)
	} else {
		st.rtt = st.rtt*0.8 + float64(ms)*0.2
	}
	if e.allDown {
		e.allDown, e.incident, e.alerted = false, time.Time{}, false
		e.eventLocked("Rétabli", "La connexion est revenue", st.Name+" a répondu en "+strconv.FormatInt(ms, 10)+" ms")
	}
	if e.announce && i == e.current {
		e.announce = false
		e.eventLocked("Relais", st.Name+" prend le relais", "Première réponse en "+strconv.FormatInt(ms, 10)+" ms")
	}
	if i == e.current {
		e.trackLocked(i)
	}
	now := time.Now().Unix()
	if n := len(e.samples); n > 0 && e.samples[n-1].Server == st.ID && now-e.samples[n-1].T < floSampleStep {
		last := &e.samples[n-1]
		last.Ms = (last.Ms*last.n + ms) / (last.n + 1)
		last.n++
	} else {
		e.samples = append(e.samples, floSample{T: now, Ms: ms, Server: st.ID, n: 1})
	}
	for len(e.samples) > 0 && now-e.samples[0].T > floSampleKeep {
		e.samples = e.samples[1:]
	}
}

// failed enregistre une panne confirmée et passe au premier serveur qui vient de répondre.
func (e *floEngine) failed(i int, errs []error) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if !e.online {
		return
	}
	next := slices.Index(errs, nil)
	for j, st := range e.servers {
		st.down, st.okProbes = next >= 0 && errs[j] != nil && !st.skip, 0
	}
	if next < 0 {
		e.current, e.announce, e.allDownAt = e.firstLocked(), false, time.Now()
		if !e.allDown {
			e.allDown, e.incident, e.alerted = true, time.Now(), false
			e.eventLocked("Panne", "Aucun serveur ne répond", floReason(errs[i]))
			e.turnLocked("down", floReason(errs[i]))
			e.trackLocked(-1)
		}
		return
	}
	detail := floReason(errs[i])
	if e.servers[i].proto() == "DoH3" && !e.servers[i].NoFallback {
		detail += ", en DoH3 et en DoH"
	}
	e.eventLocked("Panne", e.servers[i].Name+" ne répond plus", detail)
	e.turnLocked("relay", e.servers[i].Name+" ne répond plus : "+detail)
	if e.current == e.firstLocked() || e.allDown {
		e.incident, e.alerted = time.Now(), false
	}
	e.current, e.announce = next, true
}

func floReason(err error) string {
	if err == nil {
		return ""
	}
	var netErr net.Error
	if errors.As(err, &netErr) && netErr.Timeout() || errors.Is(err, os.ErrDeadlineExceeded) {
		return "Délai dépassé"
	}
	message := err.Error()
	if strings.Contains(message, "deadline exceeded") {
		return "Délai dépassé"
	}
	if strings.Contains(message, "unreachable") {
		return "Réseau injoignable"
	}
	if strings.Contains(message, "certificate") || strings.Contains(message, "x509") {
		return "Certificat refusé"
	}
	if len(message) > 140 {
		message = message[:140]
	}
	return message
}

// rebuild ferme les connexions en cours : elles peuvent être mortes après un changement de réseau.
func (e *floEngine) rebuild(minimum time.Duration) {
	e.mu.Lock()
	if time.Since(e.lastRebuild) < minimum {
		e.mu.Unlock()
		return
	}
	e.lastRebuild = time.Now()
	e.mu.Unlock()
	// DNSCrypt et ODoH : les prises UDP ne sont plus réutilisées, les connexions inactives sont fermées.
	e.proxy.udpConnPool.Close()
	e.proxy.xTransport.transport.CloseIdleConnections()
	for _, st := range e.servers {
		for _, up := range []floUpstream{st.own, st.cell} {
			if up != nil {
				up.reset()
			}
		}
	}
}

// touch note une requête et réveille les boucles endormies.
func (e *floEngine) touch() {
	e.touched.Store(time.Now().Unix())
	for _, wake := range e.wakes {
		select {
		case wake <- struct{}{}:
		default:
		}
	}
}

// quiet est vrai quand l'iPhone ne demande plus rien : les boucles attendent alors la prochaine requête, sans minuterie.
func (e *floEngine) quiet() bool {
	return time.Now().Unix()-e.touched.Load() > int64(floQuiet.Seconds())
}

var floTidying sync.Map

// floTidy ferme les prises UDP inutilisées. Remplace la boucle permanente de dnscrypt-proxy (voir patch.sh) : rien ne tourne sans prise ouverte.
func floTidy(p *UDPConnPool) {
	if _, waiting := floTidying.LoadOrStore(p, true); waiting {
		return
	}
	time.AfterFunc(UDPPoolCleanupInterval, func() {
		floTidying.Delete(p)
		p.cleanupStale()
		if n, _ := p.Stats(); n > 0 {
			floTidy(p)
		}
	})
}

// recoverLoop teste les serveurs en panne, seulement si le DNS sert (batterie).
func (e *floEngine) recoverLoop() {
	for {
		if e.quiet() {
			select {
			case <-e.stop:
				return
			case <-e.wakes[0]:
			}
		}
		select {
		case <-e.stop:
			return
		case <-time.After(e.probeEvery):
		}
		e.mu.Lock()
		idle := !e.online || time.Since(e.lastQuery) > 2*time.Minute
		var targets []int
		for i, st := range e.servers {
			if st.down && !st.skip && !idle {
				targets = append(targets, i)
			}
		}
		e.mu.Unlock()
		for _, i := range targets {
			_, err := e.probe(e.servers[i])
			e.probed(i, err)
		}
		if !idle {
			for _, st := range e.servers {
				if doh, ok := st.up().(*floDoH); ok {
					doh.retryH3(floRootQuery().Data, e.timeout)
				}
			}
			e.watch()
		}
		e.stats.save(false)
		e.saveHistory(false)
		e.saveQueries(false)
		if e.radar != nil {
			e.radar.save(false)
		}
	}
}

func (e *floEngine) probe(st *floState) (time.Duration, error) {
	return floProbe(e.proxy, st, st.limit(e.timeout))
}

func (e *floEngine) probed(i int, err error) {
	e.mu.Lock()
	defer e.mu.Unlock()
	st := e.servers[i]
	if !st.down || st.skip {
		return
	}
	if err != nil {
		st.okProbes = 0
		return
	}
	st.okProbes++
	if st.okProbes < 3 {
		return
	}
	st.down = false
	if e.cfg.ReturnToFirst && i < e.current {
		e.current, e.announce = i, false
		if i == e.firstLocked() {
			e.incident, e.alerted = time.Time{}, false
		}
		e.eventLocked("Rétabli", "Retour sur "+st.Name, "3 tests réussis de suite")
		e.turnLocked("back", st.Name+" a réussi 3 tests de suite")
	}
}

// floRootQuery est la question des contrôles : les serveurs racine, sans rien révéler.
func floRootQuery() *dns.Msg {
	msg := dns.NewMsg(".", dns.TypeNS)
	msg.RecursionDesired = true
	msg.UDPSize = uint16(MaxDNSPacketSize)
	_ = msg.Pack()
	return msg
}

func floProbe(proxy *Proxy, st *floState, timeout time.Duration) (time.Duration, error) {
	msg := floRootQuery()
	ps := NewPluginsState(proxy, "local_doh", nil, proxy.xTransport.mainProto, time.Now())
	ps.questionMsg = msg
	ps.sessionData["flo_quiet"] = true
	if st.up() == nil {
		if _, err := st.prepare(proxy); err != nil {
			return 0, err
		}
	}
	start := time.Now()
	var response []byte
	var err error
	if doh, ok := st.up().(*floDoH); ok {
		response, err = doh.race(msg.Data, timeout, 0) // contrôle : HTTP/3 et HTTP/2 ensemble
	} else {
		response, err = st.exchange(proxy, &ps, msg.Data, timeout)
	}
	if err != nil {
		return 0, err
	}
	if rcode := Rcode(response); rcode != dns.RcodeSuccess {
		return 0, fmt.Errorf("réponse en erreur (%d)", rcode)
	}
	return time.Since(start), nil
}

// network reçoit chaque changement du réseau. moved : la route a changé ou l'iPhone sort de veille.
func (e *floEngine) network(iface, ssid string, moved bool) {
	e.mu.Lock()
	changed := iface != e.iface || ssid != e.ssid
	previous := e.iface
	e.iface, e.ssid, e.online = iface, ssid, iface != "none"
	if e.online {
		for _, st := range e.servers {
			st.onCell.Store(iface == "cellular")
		}
		e.placeLocked(iface)
	}
	e.allDownAt = time.Time{} // nouveau réseau : on réessaie tout de suite
	e.rule, e.excluded = "", nil
	for _, r := range e.cfg.Rules {
		if r.Iface != "any" && r.Iface != iface {
			continue
		}
		if len(r.SSIDs) > 0 && !floContains(r.SSIDs, ssid) {
			continue
		}
		e.rule, e.excluded = r.Name, r.Excluded
		break
	}
	if changed {
		e.offlineLocked(iface, previous)
		if iface != "none" && previous != iface {
			e.turnLocked("network", "")
		}
		detail := ""
		if e.rule != "" {
			detail = "Règle « " + e.rule + " »"
		}
		label := map[string]string{"wifi": "Wi-Fi", "cellular": "réseau mobile", "none": "hors ligne"}[iface]
		switch {
		case iface == "none":
			e.eventLocked("Réseau", "Plus de réseau", "")
		case previous == "" || previous == "none":
			e.eventLocked("Réseau", "Connecté : "+label, detail)
		default:
			e.eventLocked("Réseau", "Passage : "+label, detail)
		}
	}
	reopen := e.cfg.Reopen && e.online && previous != "" && (changed || moved)
	e.mu.Unlock()
	if e.full != nil && previous != "" && previous != iface {
		e.full.cut()
	}
	e.detail("Signal réseau : "+iface, fmt.Sprintf("changement %t, nouvelle route ou réveil %t, connexions rouvertes %t", changed, moved, reopen))
	if reopen {
		for _, st := range e.servers {
			if !changed {
				break // simple réveil : DoH3 garde son délai avant le prochain essai
			}
			for _, doh := range st.dohs() {
				doh.useH3()
			}
		}
		e.rebuild(time.Second)
	}
}

func floContains(list []string, value string) bool {
	for _, item := range list {
		if item == value {
			return true
		}
	}
	return false
}

func (e *floEngine) event(kind, title, detail string) {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.eventLocked(kind, title, detail)
}

func (e *floEngine) eventLocked(kind, title, detail string) {
	major := slices.Contains([]string{"Panne", "Relais", "Rétabli", "Erreur"}, kind)
	if level := e.level.Load(); level < floLevelMajor || level < floLevelNormal && !major {
		return
	}
	e.seq++
	e.events = append(e.events, floEvent{T: time.Now().Unix(), Kind: kind, Title: title, Detail: detail})
	e.trimEvents()
	events := append([]floEvent(nil), e.events...)
	go e.writeEvents(events)
}

// detail garde une étape interne, au niveau débogage. Aucun nom de site n'y figure.
func (e *floEngine) detail(title, text string) {
	if e.level.Load() < floLevelDebug {
		return
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	e.seq++
	e.details = append(e.details, floEvent{T: time.Now().Unix(), Kind: "Détail", Title: title, Detail: text})
	if len(e.details) > floMaxDetails {
		e.details = slices.Clone(e.details[len(e.details)-floMaxDetails:])
	}
}

// Le niveau se change sans redémarrer le tunnel. Il est retenu tant que la configuration ne change pas.
type floSavedLevel struct {
	Base  int `json:"base"`
	Level int `json:"level"`
}

func (e *floEngine) levelPath() string { return filepath.Join(e.cfg.Dir, "level.json") }

func (e *floEngine) loadLevel() int {
	var saved floSavedLevel
	if raw, err := os.ReadFile(e.levelPath()); err == nil && json.Unmarshal(raw, &saved) == nil && saved.Base == e.cfg.LogLevel {
		return saved.Level
	}
	return e.cfg.LogLevel
}

func (e *floEngine) setLevel(level int) {
	level = min(max(level, floLevelNone), floLevelDebug)
	e.level.Store(int32(level))
	if raw, err := json.Marshal(floSavedLevel{e.cfg.LogLevel, level}); err == nil {
		_ = os.WriteFile(e.levelPath(), raw, 0o600)
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	if level < floLevelDebug {
		e.details = nil
	}
	if level < floLevelNormal {
		e.queries = nil
	}
	if level == floLevelNone {
		e.spans = nil
	}
	e.seq++
}

func (e *floEngine) trimEvents() {
	oldest := time.Now().Add(-time.Duration(max(1, e.cfg.KeepDays)) * 24 * time.Hour).Unix()
	for len(e.events) > 0 && (e.events[0].T < oldest || len(e.events) > floMaxEvents) {
		e.events = e.events[1:]
	}
}

var floEventsMu sync.Mutex

func (e *floEngine) writeEvents(events []floEvent) {
	floEventsMu.Lock()
	defer floEventsMu.Unlock()
	if raw, err := json.Marshal(events); err == nil {
		_ = os.WriteFile(filepath.Join(e.cfg.Dir, "events.json"), raw, 0o600)
	}
}

func (e *floEngine) saveEvents() {
	e.mu.Lock()
	events := append([]floEvent(nil), e.events...)
	e.mu.Unlock()
	e.writeEvents(events)
}

func (e *floEngine) loadEvents() {
	raw, err := os.ReadFile(filepath.Join(e.cfg.Dir, "events.json"))
	if err != nil || e.level.Load() == floLevelNone {
		return
	}
	var events []floEvent
	if json.Unmarshal(raw, &events) == nil {
		e.events = append(events, e.events...)
		e.trimEvents()
	}
}

type floServerState struct {
	ID    string `json:"id"`
	State string `json:"state"` // current, ready, down, off
	Ms    int64  `json:"ms"`
	Proto string `json:"proto"` // protocole réellement utilisé
}

func (e *floEngine) state() map[string]any {
	e.mu.Lock()
	defer e.mu.Unlock()
	servers := make([]floServerState, len(e.servers))
	for i, st := range e.servers {
		s := "ready"
		if st.skip {
			s = "off"
		} else if st.down {
			s = "down"
		} else if i == e.current {
			s = "current"
		}
		servers[i] = floServerState{ID: st.ID, State: s, Ms: int64(st.rtt), Proto: st.live()}
	}
	var last *floEvent // dernière panne, pour l'écran État
	for i := len(e.events) - 1; i >= 0 && last == nil; i-- {
		if e.events[i].Kind == "Panne" {
			event := e.events[i]
			last = &event
		}
	}
	entries := 0
	if lists := e.lists.Load(); lists != nil {
		for _, l := range *lists {
			entries += len(l.hashes)
		}
	}
	latest := ""
	if floNewer(e.update.Latest, AppVersion) {
		latest = e.update.Latest
	}
	switched, switches := e.lastSwitchLocked()
	e.wall.mu.Lock()
	walled, refused := e.wall.routes, e.wall.refused
	e.wall.mu.Unlock()
	var memory runtime.MemStats
	runtime.ReadMemStats(&memory)
	return map[string]any{
		"memory": memory.Sys - memory.HeapReleased, "servers": servers, "samples": append([]floSample{}, e.samples...),
		"total": e.total, "cached": e.cached, "blocked": e.blocked, "started": e.started.Unix(),
		"iface": e.iface, "ssid": e.ssid, "rule": e.rule, "allDown": e.allDown, "last": last,
		"filterEntries": entries, "engine": AppVersion, "pausedUntil": e.lift.Until, "update": latest,
		"first": e.servers[e.firstLocked()].ID, "level": e.level.Load(),
		"switches": switches, "switched": switched, "walled": walled, "refused": refused, "full": e.full != nil,
	}
}

// Commandes de l'appli, en JSON.
func floCommand(raw []byte) []byte {
	var cmd struct {
		Cmd     string    `json:"cmd"`
		Iface   string    `json:"iface"`
		SSID    string    `json:"ssid"`
		Moved   bool      `json:"moved"`
		Path    string    `json:"path"`
		Stamp   string    `json:"stamp"`
		Port    int       `json:"port"`
		Token   string    `json:"token"`
		Action  string    `json:"action"`
		Domain  string    `json:"domain"`
		Level   int       `json:"level"`
		Minutes int       `json:"minutes"`
		Since   int64     `json:"since"`
		Config  floConfig `json:"config"`
	}
	reply := func(v any) []byte {
		out, err := json.Marshal(v)
		if err != nil {
			return []byte(`{"error":"json"}`)
		}
		return out
	}
	if err := json.Unmarshal(raw, &cmd); err != nil {
		return reply(map[string]string{"error": err.Error()})
	}
	switch cmd.Cmd {
	case "test": // hors tunnel : teste cmd.config.servers[0]
		ms, err := floTest(&cmd.Config)
		if err != nil {
			return reply(map[string]any{"error": floReason(err)})
		}
		return reply(map[string]any{"ms": ms})
	case "remote":
		out, err := floRemote(cmd.Port, floRequest{cmd.Token, cmd.Action, cmd.Domain, cmd.Minutes, cmd.Level, cmd.Since})
		if err != nil {
			return reply(map[string]any{"error": err.Error()})
		}
		return out
	case "latest": // demandé depuis l'appli
		latest, err := floLatest()
		if err != nil {
			return reply(map[string]any{"error": floReason(err)})
		}
		return reply(map[string]any{"latest": latest, "newer": floNewer(latest, AppVersion)})
	case "stamp":
		s, err := floServerFromStamp(cmd.Stamp)
		if err != nil {
			return reply(map[string]any{"error": err.Error()})
		}
		return reply(map[string]any{"server": s})
	case "catalogue":
		return reply(map[string]any{"entries": floCatalogue(cmd.Path)})
	}
	e := flo.Load()
	if e == nil {
		return reply(map[string]string{"error": "moteur arrêté"})
	}
	switch cmd.Cmd {
	case "state":
		return reply(e.state())
	case "log":
		e.mu.Lock()
		if cmd.Since != 0 && cmd.Since == e.seq {
			e.mu.Unlock()
			return reply(map[string]any{"seq": cmd.Since, "same": true})
		}
		log := map[string]any{"events": append([]floEvent{}, e.events...), "queries": append([]floQuery{}, e.queries...),
			"details": append([]floEvent{}, e.details...), "seq": e.seq}
		e.mu.Unlock()
		return reply(log)
	case "clear":
		e.clearLog()
		return reply(map[string]bool{"ok": true})
	case "wipe": // journal, historique, statistiques et compteurs
		e.clearLog()
		e.clearHistory()
		e.stats.clear()
		if e.radar != nil {
			e.radar.clear()
		} else {
			_ = os.Remove(filepath.Join(e.cfg.Dir, "radar.json"))
		}
		floProbeNow.report(true)
		e.mu.Lock()
		e.total, e.cached, e.blocked, e.samples = 0, 0, 0, nil
		e.mu.Unlock()
		return reply(map[string]bool{"ok": true})
	case "history":
		e.mu.Lock()
		spans := append([]floSpan{}, e.spans...)
		e.mu.Unlock()
		return reply(map[string]any{"spans": spans})
	case "clearHistory":
		e.clearHistory()
		return reply(map[string]bool{"ok": true})
	case "storage":
		return reply(e.storage())
	case "inspect":
		return reply(map[string]any{"services": e.inspect(), "noBypass": e.cfg.NoBypass})
	case "routes":
		routes := e.routes()
		e.wall.mu.Lock()
		e.wall.sent = routes
		e.wall.mu.Unlock()
		return []byte(routes)
	case "stats":
		return reply(e.stats.report())
	case "clearStats":
		e.stats.clear()
		return reply(map[string]bool{"ok": true})
	case "radar":
		if e.radar == nil {
			return reply(map[string]any{"hours": []int{}, "homes": map[string]string{}})
		}
		return e.radar.report()
	case "clearRadar":
		if e.radar != nil {
			e.radar.clear()
		}
		return reply(map[string]bool{"ok": true})
	case "captureStart":
		floProbeNow.start()
		return reply(floProbeNow.report(false))
	case "capture":
		return reply(floProbeNow.report(false))
	case "captureStop":
		return reply(floProbeNow.report(true))
	case "recent":
		e.mu.Lock()
		defer e.mu.Unlock()
		return reply(map[string]any{"recent": append([]floRecent{}, e.recentLocked()...)})
	case "pause":
		e.pause(cmd.Minutes)
		return reply(map[string]bool{"ok": true})
	case "level":
		e.setLevel(cmd.Level)
		return reply(map[string]bool{"ok": true})
	case "allow":
		e.allow(cmd.Domain, cmd.Minutes)
		return reply(map[string]bool{"ok": true})
	case "network":
		e.network(cmd.Iface, cmd.SSID, cmd.Moved)
		return reply(map[string]bool{"ok": true})
	}
	return reply(map[string]string{"error": "commande inconnue"})
}

func floTest(cfg *floConfig) (int64, error) {
	if len(cfg.Servers) == 0 {
		return 0, errors.New("aucun serveur")
	}
	floTestMu.Lock()
	defer floTestMu.Unlock()
	if cfg.TimeoutMs == 0 {
		cfg.TimeoutMs = 5000
	}
	proxy, err := floNewProxy(cfg)
	if err != nil {
		return 0, err
	}
	if err := proxy.initDNSCryptClientKey(); err != nil {
		return 0, err
	}
	loggers := []Plugin{}
	proxy.pluginsGlobals.loggingPlugins = &loggers
	floRegisterRelays(proxy, cfg)
	st, err := floNewState(proxy, cfg.Servers[0], proxy.timeout)
	if err != nil {
		return 0, err
	}
	if doh, ok := st.own.(*floDoH); ok {
		doh.tcp = nil // le test ne juge que le protocole choisi
	}
	// La première requête ouvre la connexion, la seconde mesure la latence réelle.
	if _, err := floProbe(proxy, st, proxy.timeout); err != nil {
		return 0, err
	}
	elapsed, err := floProbe(proxy, st, proxy.timeout)
	if err != nil {
		return 0, err
	}
	proxy.udpConnPool.Close()
	proxy.xTransport.transport.CloseIdleConnections()
	if st.own != nil {
		st.own.reset()
	}
	return max(1, elapsed.Milliseconds()), nil
}

// floResolve traite une requête DNS brute venant du tunnel.
func floResolve(query []byte) []byte {
	e := flo.Load()
	if e == nil {
		return nil
	}
	var addr net.Addr = &net.UDPAddr{IP: net.IPv4(198, 18, 0, 1), Port: 53}
	return e.proxy.processIncomingQuery("local_doh", e.proxy.xTransport.mainProto, query, &addr, nil, time.Now(), false)
}
