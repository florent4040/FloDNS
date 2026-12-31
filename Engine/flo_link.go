package main

// Liaison appli-moteur en boucle locale (127.0.0.1), protégée par un jeton tiré au hasard.
// La messagerie d'iOS entre l'appli et l'extension ne répond pas avec une appli resignée.

import (
	"crypto/subtle"
	"encoding/binary"
	"encoding/json"
	"errors"
	"io"
	"net"
	"strconv"
	"time"
)

const floMaxFrame = 4 << 20

type floRequest struct {
	Token   string `json:"token"`
	Action  string `json:"action"`
	Domain  string `json:"domain"`
	Minutes int    `json:"minutes"`
	Level   int    `json:"level"`
	Since   int64  `json:"since"`
}

func floWriteFrame(w io.Writer, data []byte) error {
	frame := binary.BigEndian.AppendUint32(make([]byte, 0, 4+len(data)), uint32(len(data)))
	_, err := w.Write(append(frame, data...))
	return err
}

func floReadFrame(r io.Reader, limit uint32) ([]byte, error) {
	var head [4]byte
	if _, err := io.ReadFull(r, head[:]); err != nil {
		return nil, err
	}
	size := binary.BigEndian.Uint32(head[:])
	if size > limit {
		return nil, errors.New("message trop long")
	}
	data := make([]byte, size)
	_, err := io.ReadFull(r, data)
	return data, err
}

func (e *floEngine) serve() {
	if e.cfg.Port == 0 || len(e.cfg.Token) < 32 {
		return
	}
	address := net.JoinHostPort("127.0.0.1", strconv.Itoa(e.cfg.Port))
	for {
		listener, err := net.Listen("tcp4", address)
		if err == nil {
			done := make(chan struct{})
			go func() {
				select {
				case <-e.stop:
				case <-done:
				}
				listener.Close()
			}()
			for {
				conn, err := listener.Accept()
				if err != nil {
					break
				}
				go e.answer(conn)
			}
			close(done)
		}
		select {
		case <-e.stop:
			return
		case <-time.After(time.Second):
		}
	}
}

func (e *floEngine) answer(conn net.Conn) {
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(5 * time.Second))
	raw, err := floReadFrame(conn, 4096)
	if err != nil {
		return
	}
	var request floRequest
	if json.Unmarshal(raw, &request) != nil || subtle.ConstantTimeCompare([]byte(request.Token), []byte(e.cfg.Token)) != 1 {
		return
	}
	switch request.Action {
	case "state", "log", "clear", "stats", "clearStats", "recent", "pause", "allow", "level", "wipe", "history", "clearHistory", "storage", "inspect",
		"radar", "clearRadar", "capture", "captureStart", "captureStop":
		command, err := json.Marshal(map[string]any{"cmd": request.Action, "domain": request.Domain, "minutes": request.Minutes, "level": request.Level, "since": request.Since})
		if err == nil {
			_ = floWriteFrame(conn, floCommand(command))
		}
	}
}

// floRemote interroge, depuis l'appli, le moteur qui tourne dans l'extension.
func floRemote(port int, request floRequest) ([]byte, error) {
	conn, err := net.DialTimeout("tcp4", net.JoinHostPort("127.0.0.1", strconv.Itoa(port)), time.Second)
	if err != nil { // boucle locale coupée par le coupe-circuit : on passe par le tunnel
		conn, err = net.DialTimeout("tcp4", net.JoinHostPort(floTunnelDNS.String(), strconv.Itoa(port)), time.Second)
	}
	if err != nil {
		return nil, err
	}
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(4 * time.Second))
	raw, err := json.Marshal(request)
	if err != nil {
		return nil, err
	}
	if err := floWriteFrame(conn, raw); err != nil {
		return nil, err
	}
	return floReadFrame(conn, floMaxFrame)
}
