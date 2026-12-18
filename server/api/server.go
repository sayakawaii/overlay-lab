package api

import (
	"encoding/json"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"sync"
	"time"

	"github.com/gorilla/websocket"
	"github.com/sayakawaii/overlay-lab/server/capture"
	"github.com/sayakawaii/overlay-lab/server/model"
	"github.com/sayakawaii/overlay-lab/server/ovs"
)

type Server struct {
	OVS      *ovs.Client
	Sniffer  *capture.Sniffer
	Root     string
	Captures string
	upgrader websocket.Upgrader
}

func New(root string, ovsClient *ovs.Client, sniffer *capture.Sniffer) *Server {
	return &Server{
		OVS:      ovsClient,
		Sniffer:  sniffer,
		Root:     root,
		Captures: filepath.Join(root, "captures"),
		upgrader: websocket.Upgrader{CheckOrigin: func(r *http.Request) bool { return true }},
	}
}

func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/api/health", s.handleHealth)
	mux.HandleFunc("/api/topology", s.handleTopology)
	mux.HandleFunc("/api/flows", s.handleFlows)
	mux.HandleFunc("/api/ping", s.handlePing)
	mux.HandleFunc("/api/datapath/clear", s.handleClearDP)
	mux.HandleFunc("/api/capture/live", s.handleCaptureLive)
	mux.HandleFunc("/api/capture/pcaps", s.handleListPCAPs)
	mux.HandleFunc("/api/capture/pcap", s.handleReadPCAP)
	mux.HandleFunc("/api/ws/flows", s.handleWSFlows)
	mux.HandleFunc("/api/datapath/stats", s.handleDatapathStats)
	return mux
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Access-Control-Allow-Origin", "*")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func (s *Server) handleHealth(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, 200, map[string]any{"ok": true, "time": time.Now().UTC().Format(time.RFC3339)})
}

func (s *Server) handleTopology(w http.ResponseWriter, r *http.Request) {
	topo, err := s.OVS.Topology()
	if err != nil {
		writeJSON(w, 500, map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, 200, topo)
}

func (s *Server) handleFlows(w http.ResponseWriter, r *http.Request) {
	br := r.URL.Query().Get("bridge")
	if br == "" {
		brs, err := s.OVS.Bridges()
		if err != nil || len(brs) == 0 {
			writeJSON(w, 400, map[string]string{"error": "bridge required"})
			return
		}
		br = brs[0]
		for _, b := range brs {
			if b == "br-h1" {
				br = b
				break
			}
		}
	}
	ft, err := s.OVS.FlowTables(br)
	if err != nil {
		writeJSON(w, 500, map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, 200, ft)
}

func (s *Server) handlePing(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeJSON(w, 405, map[string]string{"error": "POST only"})
		return
	}
	var req model.PingRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, 400, map[string]string{"error": err.Error()})
		return
	}
	if req.SrcNS == "" {
		req.SrcNS = "ns-a1"
	}
	if req.DstIP == "" {
		req.DstIP = "10.0.0.2"
	}
	res, err := s.OVS.Ping(req.SrcNS, req.DstIP, req.Count)
	if err != nil {
		writeJSON(w, 400, map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, 200, res)
}

func (s *Server) handleClearDP(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeJSON(w, 405, map[string]string{"error": "POST only"})
		return
	}
	if err := s.OVS.ClearDatapath(); err != nil {
		writeJSON(w, 500, map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, 200, map[string]string{"ok": "cleared"})
}

func (s *Server) handleCaptureLive(w http.ResponseWriter, r *http.Request) {
	iface := r.URL.Query().Get("iface")
	if iface == "" {
		iface = "lo" // same-host VTEP short-circuit — see docs/gotchas.md
	}
	pkts, err := s.Sniffer.CaptureLive(iface, 3*time.Second, 20)
	if err != nil {
		writeJSON(w, 500, map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, 200, pkts)
}

func (s *Server) handleListPCAPs(w http.ResponseWriter, r *http.Request) {
	names, err := capture.ListPCAPs(s.Captures)
	if err != nil {
		writeJSON(w, 500, map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, 200, names)
}

func (s *Server) handleReadPCAP(w http.ResponseWriter, r *http.Request) {
	name := r.URL.Query().Get("file")
	if name == "" || filepath.Base(name) != name {
		writeJSON(w, 400, map[string]string{"error": "file query required (basename only)"})
		return
	}
	path := filepath.Join(s.Captures, name)
	pkts, err := capture.ReadPCAP(path)
	if err != nil {
		writeJSON(w, 500, map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, 200, pkts)
}

func (s *Server) handleDatapathStats(w http.ResponseWriter, r *http.Request) {
	paths := []string{
		"/run/overlay-lab/vxlanfwd-h1-stats.json",
		"/run/overlay-lab/vxlanfwd-h2-stats.json",
	}
	out := map[string]any{}
	for _, p := range paths {
		b, err := os.ReadFile(p)
		if err != nil {
			continue
		}
		var v any
		if json.Unmarshal(b, &v) == nil {
			out[filepath.Base(p)] = v
		}
	}
	if len(out) == 0 {
		writeJSON(w, 200, map[string]any{
			"available": false,
			"note":      "no vxlanfwd stats yet — run make up-fwd",
		})
		return
	}
	out["available"] = true
	writeJSON(w, 200, out)
}

func (s *Server) handleWSFlows(w http.ResponseWriter, r *http.Request) {
	conn, err := s.upgrader.Upgrade(w, r, nil)
	if err != nil {
		log.Printf("ws upgrade: %v", err)
		return
	}
	defer conn.Close()
	br := r.URL.Query().Get("bridge")
	if br == "" {
		br = "br-h1"
	}
	var mu sync.Mutex
	ticker := time.NewTicker(500 * time.Millisecond)
	defer ticker.Stop()
	for range ticker.C {
		ft, err := s.OVS.FlowTables(br)
		if err != nil {
			mu.Lock()
			_ = conn.WriteJSON(map[string]string{"error": err.Error()})
			mu.Unlock()
			return
		}
		mu.Lock()
		err = conn.WriteJSON(ft)
		mu.Unlock()
		if err != nil {
			return
		}
	}
}
