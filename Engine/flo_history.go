package main

// Historique des bascules : quel serveur a servi, quand, avec quel protocole et pourquoi. Aucun nom de site n'y figure.

import (
	"encoding/json"
	"os"
	"path/filepath"
	"slices"
	"time"
)

const (
	floHistoryDays = 30
	floHistoryMax  = 600
	floHistorySave = 5 * time.Minute
	floBlink       = 5 // secondes
)

type floSpan struct {
	T      int64  `json:"t"`
	End    int64  `json:"end"` // 0 : en cours
	Server string `json:"server"`
	Name   string `json:"name"`
	Proto  string `json:"proto"`
	Iface  string `json:"iface"`
	Kind   string `json:"kind"` // start, relay, back, proto, network, down, offline
	Why    string `json:"why"`
}

type floHistoryFile struct {
	Spans []floSpan `json:"spans"`
	Seen  int64     `json:"seen"` // dernière heure où le moteur tournait
}

func (e *floEngine) historyPath() string { return filepath.Join(e.cfg.Dir, "bascules.json") }

func (e *floEngine) loadHistory() {
	var file floHistoryFile
	raw, err := os.ReadFile(e.historyPath())
	if err != nil || json.Unmarshal(raw, &file) != nil {
		return
	}
	if n := len(file.Spans); n > 0 && file.Spans[n-1].End == 0 {
		file.Spans[n-1].End = max(file.Seen, file.Spans[n-1].T)
	}
	e.spans = file.Spans
	e.trimHistory()
}

func (e *floEngine) trimHistory() {
	oldest := time.Now().AddDate(0, 0, -floHistoryDays).Unix()
	e.spans = slices.DeleteFunc(e.spans, func(s floSpan) bool { return s.End != 0 && s.End < oldest })
	if len(e.spans) > floHistoryMax {
		e.spans = slices.Clone(e.spans[len(e.spans)-floHistoryMax:])
	}
}

func (e *floEngine) saveHistory(force bool) {
	e.mu.Lock()
	if !force && time.Since(e.historySaved) < floHistorySave {
		e.mu.Unlock()
		return
	}
	e.historySaved = time.Now()
	raw, err := json.Marshal(floHistoryFile{e.spans, time.Now().Unix()})
	e.mu.Unlock()
	if err == nil {
		floEventsMu.Lock()
		defer floEventsMu.Unlock()
		_ = os.WriteFile(e.historyPath(), raw, 0o600)
	}
}

// live rend le protocole réellement utilisé : DoH quand DoH3 ne passe pas.
func (st *floState) live() string {
	if doh, ok := st.up().(*floDoH); ok && doh.h3 && doh.overTCP() {
		return "DoH"
	}
	return st.proto()
}

// turnLocked retient la raison de la prochaine bascule, ou complète celle qui vient d'avoir lieu.
func (e *floEngine) turnLocked(kind, why string) {
	if n := len(e.spans); n > 0 && kind == "proto" && e.spans[n-1].Kind == kind && e.spans[n-1].Why == "" && time.Now().Unix()-e.spans[n-1].T <= 5 {
		e.spans[n-1].Why = why
		go e.saveHistory(true)
		return
	}
	e.turnKind, e.turnWhy = kind, why
}

// trackLocked ouvre une période quand le serveur, le protocole ou le réseau a changé. i vaut -1 quand plus rien ne répond.
func (e *floEngine) trackLocked(i int) {
	if e.iface == "" || e.level.Load() == floLevelNone {
		return
	}
	now := time.Now().Unix()
	next := floSpan{T: now, Iface: e.iface, Kind: e.turnKind, Why: e.turnWhy}
	if i >= 0 {
		st := e.servers[i]
		next.Server, next.Name, next.Proto = st.ID, st.Name, st.live()
	}
	n := len(e.spans)
	if n > 0 {
		last := &e.spans[n-1]
		same := last.Server == next.Server && last.Proto == next.Proto && last.Iface == next.Iface
		if same && last.End == 0 {
			return
		}
		if same && now-last.End < 20 && e.fresh {
			last.End, e.fresh = 0, false // le moteur a seulement redémarré, après un réglage par exemple
			return
		}
		if last.End == 0 {
			last.End = now
		}
		switch {
		case next.Iface == "none":
			next.Kind = "offline"
		case next.Server == "":
			next.Kind = "down"
		case e.fresh:
			next.Kind, next.Why = "start", ""
		case next.Kind != "":
		case last.Server != next.Server:
			next.Kind = "relay"
		case last.Iface != next.Iface:
			next.Kind = "network"
		default:
			next.Kind = "proto"
		}
	} else if next.Server != "" {
		next.Kind, next.Why = "start", ""
	}
	e.fresh, e.turnKind, e.turnWhy = false, "", ""
	e.spans = append(e.spans, next)
	e.trimHistory()
	go e.saveHistory(true)
}

// offlineLocked retient les moments sans aucun réseau, sauf les coupures d'un instant.
func (e *floEngine) offlineLocked(iface, previous string) {
	n := len(e.spans)
	if iface == "none" {
		e.closeHistoryLocked()
		if previous != "" && n > 0 {
			e.trackLocked(-1)
		}
	} else if previous == "none" && n > 0 && e.spans[n-1].Kind == "offline" && e.spans[n-1].End == 0 {
		if e.spans[n-1].End = time.Now().Unix(); e.spans[n-1].End-e.spans[n-1].T < floBlink {
			e.spans = e.spans[:n-1]
		}
	}
}

// closeHistory termine la période en cours : hors ligne, ou moteur arrêté.
func (e *floEngine) closeHistoryLocked() {
	if n := len(e.spans); n > 0 && e.spans[n-1].End == 0 {
		e.spans[n-1].End = time.Now().Unix()
	}
}

// lastSwitchLocked rend la dernière bascule entre serveurs et leur nombre sur 24 heures.
func (e *floEngine) lastSwitchLocked() (last *floSpan, count int) {
	since := time.Now().Add(-24 * time.Hour).Unix()
	for i := len(e.spans) - 1; i >= 0; i-- {
		if k := e.spans[i].Kind; k != "relay" && k != "back" {
			continue
		}
		if last == nil {
			span := e.spans[i]
			last = &span
		}
		if e.spans[i].T >= since {
			count++
		}
	}
	return last, count
}

func (e *floEngine) turn(kind, why string) {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.turnLocked(kind, why)
}

func (e *floEngine) clearHistory() {
	e.mu.Lock()
	e.spans = nil
	e.mu.Unlock()
	e.saveHistory(true)
}

// --- Requêtes du journal

func (e *floEngine) maxQueries() int {
	if e.cfg.MaxQueries <= 0 {
		return 1000
	}
	return min(e.cfg.MaxQueries, floMaxQueries)
}

func (e *floEngine) addQueryLocked(q floQuery) {
	e.seq++
	e.queries = append(e.queries, q)
	if limit := e.maxQueries(); len(e.queries) > limit {
		e.queries = slices.Clone(e.queries[len(e.queries)-limit:])
	}
}

func (e *floEngine) queriesPath() string { return filepath.Join(e.cfg.Dir, "requetes.json") }

func (e *floEngine) loadQueries() {
	if !e.cfg.KeepQueries || e.level.Load() < floLevelNormal {
		_ = os.Remove(e.queriesPath())
		return
	}
	raw, err := os.ReadFile(e.queriesPath())
	if err != nil || json.Unmarshal(raw, &e.queries) != nil {
		return
	}
	oldest := time.Now().AddDate(0, 0, -max(1, e.cfg.KeepDays)).Unix()
	e.queries = slices.DeleteFunc(e.queries, func(q floQuery) bool { return q.T < oldest })
	e.queries = e.queries[max(0, len(e.queries)-e.maxQueries()):]
}

func (e *floEngine) saveQueries(force bool) {
	e.mu.Lock()
	if !e.cfg.KeepQueries || e.savedSeq == e.seq || !force && time.Since(e.queriesSaved) < floHistorySave {
		e.mu.Unlock()
		return
	}
	e.queriesSaved, e.savedSeq = time.Now(), e.seq
	raw, err := json.Marshal(e.queries)
	e.mu.Unlock()
	if err == nil {
		_ = os.WriteFile(e.queriesPath(), raw, 0o600)
	}
}

func (e *floEngine) clearLog() {
	e.mu.Lock()
	e.events, e.queries, e.recent, e.details = nil, nil, nil, nil
	e.seq++
	e.mu.Unlock()
	e.saveEvents()
	e.saveQueries(true)
}

// storage rend la place occupée par type de fichier, en octets.
func (e *floEngine) storage() map[string]int64 {
	out := map[string]int64{"log": 0, "history": 0, "stats": 0, "lists": 0}
	kinds := map[string]string{"events.json": "log", "requetes.json": "log", "bascules.json": "history", "stats.json": "stats", "radar.json": "stats"}
	files, _ := os.ReadDir(e.cfg.Dir)
	for _, f := range files {
		info, err := f.Info()
		if err != nil {
			continue
		}
		if kind := kinds[f.Name()]; kind != "" {
			out[kind] += info.Size()
		} else if ok, _ := filepath.Match("liste-*", f.Name()); ok {
			out["lists"] += info.Size()
		}
	}
	return out
}

// dropLists efface les fichiers des listes qui ne sont plus actives.
func (e *floEngine) dropLists() {
	files, _ := filepath.Glob(filepath.Join(e.cfg.Dir, "liste-*"))
	for _, path := range files {
		if !slices.ContainsFunc(e.cfg.Lists, func(l floList) bool { return e.listPath(l) == path }) {
			_ = os.Remove(path)
		}
	}
}
