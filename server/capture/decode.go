package capture

import (
	"encoding/hex"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/google/gopacket"
	"github.com/google/gopacket/pcap"
	"github.com/sayakawaii/overlay-lab/server/model"
)

// Sniffer captures VXLAN from a live interface or reads a pcap file.
type Sniffer struct {
	mu       sync.Mutex
	lastLive []model.PacketView
	maxKeep  int
}

func NewSniffer() *Sniffer {
	return &Sniffer{maxKeep: 50}
}

func (s *Sniffer) LastLive() []model.PacketView {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := make([]model.PacketView, len(s.lastLive))
	copy(out, s.lastLive)
	return out
}

func (s *Sniffer) push(pv model.PacketView) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.lastLive = append(s.lastLive, pv)
	if len(s.lastLive) > s.maxKeep {
		s.lastLive = s.lastLive[len(s.lastLive)-s.maxKeep:]
	}
}

// CaptureLive sniffs iface for duration, filtering UDP/4789.
func (s *Sniffer) CaptureLive(iface string, duration time.Duration, maxPkts int) ([]model.PacketView, error) {
	handle, err := pcap.OpenLive(iface, 65535, true, time.Second)
	if err != nil {
		return nil, err
	}
	defer handle.Close()
	if err := handle.SetBPFFilter("udp port 4789"); err != nil {
		return nil, err
	}
	src := gopacket.NewPacketSource(handle, handle.LinkType())
	deadline := time.After(duration)
	var out []model.PacketView
	for {
		select {
		case <-deadline:
			return out, nil
		case pkt, ok := <-src.Packets():
			if !ok {
				return out, nil
			}
			pv := DecodeBytes(pkt.Data(), pkt.Metadata().Timestamp, "live:"+iface)
			if pv.VNI == nil && !strings.Contains(pv.Summary, "VXLAN") {
				continue
			}
			s.push(pv)
			out = append(out, pv)
			if maxPkts > 0 && len(out) >= maxPkts {
				return out, nil
			}
		}
	}
}

// ReadPCAP decodes all VXLAN frames from a file under captures/.
func ReadPCAP(path string) ([]model.PacketView, error) {
	handle, err := pcap.OpenOffline(path)
	if err != nil {
		return nil, err
	}
	defer handle.Close()
	src := gopacket.NewPacketSource(handle, handle.LinkType())
	var out []model.PacketView
	base := filepath.Base(path)
	for pkt := range src.Packets() {
		pv := DecodeBytes(pkt.Data(), pkt.Metadata().Timestamp, "pcap:"+base)
		if pv.VNI != nil || strings.Contains(strings.ToUpper(pv.Summary), "VXLAN") {
			out = append(out, pv)
		}
	}
	return out, nil
}

func ListPCAPs(dir string) ([]string, error) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return nil, err
	}
	var names []string
	for _, e := range entries {
		if e.IsDir() {
			continue
		}
		n := e.Name()
		if strings.HasSuffix(strings.ToLower(n), ".pcap") || strings.HasSuffix(strings.ToLower(n), ".pcapng") {
			names = append(names, n)
		}
	}
	return names, nil
}

// DecodeBytes builds PacketView via libvxlan (C). Timestamp may be zero.
func DecodeBytes(data []byte, ts time.Time, source string) model.PacketView {
	if ts.IsZero() {
		ts = time.Now().UTC()
	}
	pv := model.PacketView{
		Timestamp: ts.UTC().Format(time.RFC3339Nano),
		Length:    len(data),
		Hex:       hex.EncodeToString(data),
		Source:    source,
	}
	layers, vni, summary, err := describeFrame(data)
	if err != nil {
		pv.Summary = fmt.Sprintf("decode error: %v", err)
		return pv
	}
	pv.Layers = layers
	pv.VNI = vni
	pv.Summary = summary
	return pv
}
