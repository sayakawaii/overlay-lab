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
	"github.com/google/gopacket/layers"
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
			pv := DecodePacket(pkt, "live:"+iface)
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
		pv := DecodePacket(pkt, "pcap:"+base)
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

// DecodePacket builds a byte-accurate layered view (RFC 7348 VXLAN fields).
func DecodePacket(pkt gopacket.Packet, source string) model.PacketView {
	data := pkt.Data()
	pv := model.PacketView{
		Timestamp: pkt.Metadata().Timestamp.UTC().Format(time.RFC3339Nano),
		Length:    len(data),
		Hex:       hex.EncodeToString(data),
		Source:    source,
		Summary:   pkt.String(),
	}

	offset := 0
	for _, l := range pkt.Layers() {
		layer := model.Layer{
			Name:   l.LayerType().String(),
			Offset: offset,
			Length: len(l.LayerContents()),
		}
		switch tl := l.(type) {
		case *layers.Ethernet:
			layer.Fields = ethFields(tl, offset)
		case *layers.IPv4:
			layer.Fields = ipv4Fields(tl, offset)
		case *layers.UDP:
			layer.Fields = udpFields(tl, offset)
		case *layers.VXLAN:
			layer.Fields = vxlanFields(tl, offset)
			v := tl.VNI
			pv.VNI = &v
			pv.Summary = fmt.Sprintf("VXLAN VNI=%d %s", v, summarizeInner(pkt))
		case *layers.ICMPv4:
			layer.Fields = []model.Field{{
				Name: "Type", Value: fmt.Sprintf("%d", tl.TypeCode.Type()),
				Offset: offset, Length: 1, Description: "ICMP type",
			}, {
				Name: "Code", Value: fmt.Sprintf("%d", tl.TypeCode.Code()),
				Offset: offset + 1, Length: 1,
			}}
		}
		pv.Layers = append(pv.Layers, layer)
		offset += len(l.LayerContents())
	}
	return pv
}

func summarizeInner(pkt gopacket.Packet) string {
	var parts []string
	if ip, ok := pkt.Layer(layers.LayerTypeIPv4).(*layers.IPv4); ok {
		parts = append(parts, fmt.Sprintf("%s→%s", ip.SrcIP, ip.DstIP))
	}
	if icmp, ok := pkt.Layer(layers.LayerTypeICMPv4).(*layers.ICMPv4); ok {
		parts = append(parts, fmt.Sprintf("ICMP %d", icmp.TypeCode.Type()))
	}
	return strings.Join(parts, " ")
}

func ethFields(e *layers.Ethernet, off int) []model.Field {
	return []model.Field{
		{Name: "DstMAC", Value: e.DstMAC.String(), Offset: off, Length: 6},
		{Name: "SrcMAC", Value: e.SrcMAC.String(), Offset: off + 6, Length: 6},
		{Name: "EtherType", Value: fmt.Sprintf("0x%04x", uint16(e.EthernetType)), Offset: off + 12, Length: 2},
	}
}

func ipv4Fields(ip *layers.IPv4, off int) []model.Field {
	return []model.Field{
		{Name: "Version", Value: fmt.Sprintf("%d", ip.Version), Offset: off, Length: 1, Description: "high nibble"},
		{Name: "IHL", Value: fmt.Sprintf("%d", ip.IHL), Offset: off, Length: 1, Description: "low nibble"},
		{Name: "TotalLength", Value: fmt.Sprintf("%d", ip.Length), Offset: off + 2, Length: 2},
		{Name: "TTL", Value: fmt.Sprintf("%d", ip.TTL), Offset: off + 8, Length: 1},
		{Name: "Protocol", Value: fmt.Sprintf("%d", ip.Protocol), Offset: off + 9, Length: 1},
		{Name: "SrcIP", Value: ip.SrcIP.String(), Offset: off + 12, Length: 4},
		{Name: "DstIP", Value: ip.DstIP.String(), Offset: off + 16, Length: 4},
	}
}

func udpFields(u *layers.UDP, off int) []model.Field {
	return []model.Field{
		{Name: "SrcPort", Value: fmt.Sprintf("%d", u.SrcPort), Offset: off, Length: 2, Description: "ECMP entropy"},
		{Name: "DstPort", Value: fmt.Sprintf("%d", u.DstPort), Offset: off + 2, Length: 2, Description: "4789 = VXLAN"},
		{Name: "Length", Value: fmt.Sprintf("%d", u.Length), Offset: off + 4, Length: 2},
		{Name: "Checksum", Value: fmt.Sprintf("0x%04x", u.Checksum), Offset: off + 6, Length: 2},
	}
}

func vxlanFields(v *layers.VXLAN, off int) []model.Field {
	// RFC 7348: 8-byte header — Flags(8) | Reserved(24) | VNI(24) | Reserved(8)
	flags := byte(0)
	if v.ValidIDFlag {
		flags |= 0x08
	}
	return []model.Field{
		{Name: "Flags", Value: fmt.Sprintf("0x%02x", flags), Offset: off, Length: 1, Description: "I flag (bit 3) = VNI valid (RFC 7348)"},
		{Name: "Reserved", Value: "0", Offset: off + 1, Length: 3, Description: "Must be zero"},
		{Name: "VNI", Value: fmt.Sprintf("%d", v.VNI), Offset: off + 4, Length: 3, Description: "24-bit VXLAN Network Identifier"},
		{Name: "Reserved2", Value: "0", Offset: off + 7, Length: 1, Description: "Must be zero"},
	}
}
