package main

// Fiabilité par serveur, protocole et réseau, compteurs par jour, blocages récents, pause des filtres, alertes.

import (
	"encoding/json"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

const (
	floStatsDays  = 7
	floStatsNames = 300
	floStatsSave  = 5 * time.Minute
	floRecentKeep = 10 * time.Minute
	floRecentMax  = 60
)

type floHealth struct {
	Day    string `json:"day"`
	Server string `json:"server"`
	Proto  string `json:"proto"`
	Iface  string `json:"iface"`
	OK     int64  `json:"ok"`
	Fail   int64  `json:"fail"`
	Ms     int64  `json:"ms"` // somme, pour la moyenne
}

type floDay struct {
	Day     string           `json:"day"`
	Total   int64            `json:"total"`
	Cached  int64            `json:"cached"`
	Blocked int64            `json:"blocked"`
	Names   map[string]int64 `json:"names,omitempty"`
}

type floPending struct {
	health floHealth
	at     time.Time
}

type floStats struct {
	mu      sync.Mutex
	path    string
	health  []*floHealth
	days    []*floDay
	pending []floPending
	lastOK  time.Time
	dirty   bool
	savedAt time.Time
}

type floStatsFile struct {
	Health []*floHealth `json:"health"`
	Days   []*floDay    `json:"days"`
}

func floToday() string { return time.Now().Format(time.DateOnly) }

func floLoadStats(dir string) *floStats {
	s := &floStats{path: filepath.Join(dir, "stats.json"), savedAt: time.Now()}
	var file floStatsFile
	if raw, err := os.ReadFile(s.path); err == nil && json.Unmarshal(raw, &file) == nil {
		s.health, s.days = file.Health, file.Days
	}
	s.trim()
	return s
}

func (s *floStats) trim() {
	oldest := time.Now().AddDate(0, 0, 1-floStatsDays).Format(time.DateOnly)
	s.health = slices.DeleteFunc(s.health, func(h *floHealth) bool { return h == nil || h.Day < oldest })
	s.days = slices.DeleteFunc(s.days, func(d *floDay) bool { return d == nil || d.Day < oldest })
}

func (s *floStats) add(h floHealth) {
	for _, old := range s.health {
		if old.Day == h.Day && old.Server == h.Server && old.Proto == h.Proto && old.Iface == h.Iface {
			old.OK += h.OK
			old.Fail += h.Fail
			old.Ms += h.Ms
			s.dirty = true
			return
		}
	}
	s.trim()
	s.health = append(s.health, &h)
	s.dirty = true
}

// note compte un essai. Un échec n'est retenu que si le réseau marchait : une autre réponse est arrivée pendant ou juste après.
func (s *floStats) note(server, proto, iface string, start time.Time, err error) {
	now := time.Now()
	h := floHealth{Day: floToday(), Server: server, Proto: proto, Iface: iface}
	s.mu.Lock()
	defer s.mu.Unlock()
	if err == nil {
		h.OK, h.Ms = 1, max(1, now.Sub(start).Milliseconds())
		s.lastOK = now
		for _, p := range s.pending {
			if now.Sub(p.at) < 10*time.Second {
				s.add(p.health)
			}
		}
		s.pending = s.pending[:0]
		s.add(h)
		return
	}
	h.Fail = 1
	if s.lastOK.After(start) {
		s.add(h)
	} else if len(s.pending) < 100 {
		s.pending = append(s.pending, floPending{h, now})
	}
}

func (s *floStats) count(status, name string, keepName bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	today := floToday()
	if n := len(s.days); n == 0 || s.days[n-1].Day != today {
		s.trim()
		s.days = append(s.days, &floDay{Day: today})
	}
	d := s.days[len(s.days)-1]
	d.Total++
	s.dirty = true
	switch status {
	case "cache":
		d.Cached++
	case "blocked":
		d.Blocked++
		if !keepName {
			return
		}
		if d.Names == nil {
			d.Names = map[string]int64{}
		}
		if _, known := d.Names[name]; known || len(d.Names) < floStatsNames {
			d.Names[name]++
		}
	}
}

func (s *floStats) save(force bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.dirty || !force && time.Since(s.savedAt) < floStatsSave {
		return
	}
	s.dirty, s.savedAt = false, time.Now()
	if raw, err := json.Marshal(floStatsFile{s.health, s.days}); err == nil {
		_ = os.WriteFile(s.path, raw, 0o600)
	}
}

func (s *floStats) clear() {
	s.mu.Lock()
	s.health, s.days, s.pending, s.dirty = nil, nil, nil, true
	s.mu.Unlock()
	s.save(true)
}

func (s *floStats) dropNames() {
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, d := range s.days {
		if d.Names != nil {
			d.Names, s.dirty = nil, true
		}
	}
}

type floTop struct {
	Name  string `json:"name"`
	Count int64  `json:"count"`
}

func (s *floStats) report() map[string]any {
	s.mu.Lock()
	defer s.mu.Unlock()
	health, days, names := []floHealth{}, []floDay{}, map[string]int64{}
	for _, h := range s.health {
		health = append(health, *h)
	}
	for _, d := range s.days {
		for name, n := range d.Names {
			names[name] += n
		}
		days = append(days, floDay{Day: d.Day, Total: d.Total, Cached: d.Cached, Blocked: d.Blocked})
	}
	top := []floTop{}
	for name, n := range names {
		top = append(top, floTop{name, n})
	}
	slices.SortFunc(top, func(a, b floTop) int {
		if a.Count != b.Count {
			return int(b.Count - a.Count)
		}
		return strings.Compare(a.Name, b.Name)
	})
	return map[string]any{"health": health, "days": days, "top": top[:min(len(top), 50)]}
}

// note est appelé par les connexions après chaque essai.
func (e *floEngine) note(server, proto string, start time.Time, err error) {
	e.mu.Lock()
	iface, skip := e.iface, !e.online
	e.mu.Unlock()
	if iface == "" || skip {
		return
	}
	e.stats.note(server, proto, iface, start, err)
	if err == nil {
		e.detail(proto+" : réponse en "+strconv.FormatInt(time.Since(start).Milliseconds(), 10)+" ms", server)
	} else {
		e.detail(proto+" : échec après "+strconv.FormatInt(time.Since(start).Milliseconds(), 10)+" ms", server+", "+floReason(err))
	}
}

// --- Blocages récents, gardés en mémoire seulement

type floRecent struct {
	T      int64  `json:"t"`
	Name   string `json:"name"`
	Source string `json:"source"`
}

func (e *floEngine) recentLocked() []floRecent {
	oldest := time.Now().Add(-floRecentKeep).Unix()
	e.recent = slices.DeleteFunc(e.recent, func(r floRecent) bool { return r.T < oldest })
	return e.recent
}

func (e *floEngine) addRecentLocked(name, source string) {
	e.recent = slices.DeleteFunc(e.recentLocked(), func(r floRecent) bool { return r.Name == name })
	e.recent = append(e.recent, floRecent{time.Now().Unix(), name, source})
	if len(e.recent) > floRecentMax {
		e.recent = slices.Clone(e.recent[len(e.recent)-floRecentMax:])
	}
}

// --- Pause des filtres et domaines débloqués pour un temps

type floLift struct {
	Until   int64            `json:"until"`   // pause de tous les filtres
	Domains map[string]int64 `json:"domains"` // domaine et ses sous-domaines
}

func (e *floEngine) liftPath() string { return filepath.Join(e.cfg.Dir, "pause.json") }

func (e *floEngine) loadLift() {
	if raw, err := os.ReadFile(e.liftPath()); err == nil {
		_ = json.Unmarshal(raw, &e.lift)
	}
}

func (e *floEngine) saveLiftLocked() {
	now := time.Now().Unix()
	for name, until := range e.lift.Domains {
		if until <= now {
			delete(e.lift.Domains, name)
		}
	}
	if raw, err := json.Marshal(e.lift); err == nil {
		_ = os.WriteFile(e.liftPath(), raw, 0o600)
	}
}

func (e *floEngine) pause(minutes int) {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.lift.Until = 0
	if minutes > 0 {
		e.lift.Until = time.Now().Add(time.Duration(min(minutes, 24*60)) * time.Minute).Unix()
		e.eventLocked("Filtres", "Filtres en pause", "Jusqu'à "+time.Unix(e.lift.Until, 0).Format("15:04"))
	} else {
		e.eventLocked("Filtres", "Filtres réactivés", "")
	}
	e.saveLiftLocked()
	e.wall.changed()
}

func (e *floEngine) allow(domain string, minutes int) {
	domains := floDomains([]string{domain})
	if len(domains) == 0 || minutes <= 0 {
		return
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.lift.Domains == nil {
		e.lift.Domains = map[string]int64{}
	}
	e.lift.Domains[domains[0]] = time.Now().Add(time.Duration(min(minutes, 24*60)) * time.Minute).Unix()
	e.recent = slices.DeleteFunc(e.recent, func(r floRecent) bool {
		return r.Name == domains[0] || strings.HasSuffix(r.Name, "."+domains[0])
	})
	e.saveLiftLocked()
}

// lifted rend l'heure jusqu'à laquelle les filtres sont levés pour ce nom, 0 s'ils agissent.
func (e *floEngine) lifted(name string) int64 {
	e.mu.Lock()
	defer e.mu.Unlock()
	now := time.Now().Unix()
	if e.lift.Until > now {
		return e.lift.Until
	}
	for domain, until := range e.lift.Domains {
		if until > now && (name == domain || strings.HasSuffix(name, "."+domain)) {
			return until
		}
	}
	return 0
}

// --- Alertes

var (
	floNotice     atomic.Pointer[func(title, body string)]
	floDownAlert  = time.Minute
	floRelayAlert = 10 * time.Minute
)

// watch prévient une seule fois par incident, et seulement s'il dure.
func (e *floEngine) watch() {
	send := floNotice.Load()
	if send == nil || !e.cfg.Notify {
		return
	}
	e.mu.Lock()
	title, body := "", ""
	switch {
	case !e.online || e.incident.IsZero() || e.alerted:
	case e.allDown && time.Since(e.incident) >= floDownAlert:
		title, body = "Aucun serveur DNS ne répond", "FloDNS continue d'essayer. Internet peut sembler coupé."
	case !e.allDown && e.current != e.firstLocked() && time.Since(e.incident) >= floRelayAlert:
		title, body = e.servers[e.firstLocked()].Name+" ne répond plus", e.servers[e.current].Name+" assure le relais."
	}
	if title != "" {
		e.alerted = true
	}
	e.mu.Unlock()
	if title != "" {
		(*send)(title, body)
	}
}
