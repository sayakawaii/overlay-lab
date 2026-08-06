package capture_test

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/sayakawaii/overlay-lab/server/capture"
)

func TestDescribeEmpty(t *testing.T) {
	pv := capture.DecodeBytes(nil, time.Time{}, "test")
	if pv.VNI != nil {
		t.Fatalf("expected no VNI on empty")
	}
}

func TestDescribeTooShort(t *testing.T) {
	pv := capture.DecodeBytes([]byte{0, 1, 2}, time.Time{}, "test")
	if pv.VNI != nil {
		t.Fatalf("expected no VNI on truncated")
	}
}

func TestDescribeNonVXLAN(t *testing.T) {
	buf := make([]byte, 60)
	buf[12], buf[13] = 0x08, 0x00
	buf[14] = 0x45
	buf[23] = 6
	pv := capture.DecodeBytes(buf, time.Time{}, "test")
	if pv.VNI != nil {
		t.Fatalf("expected no VNI")
	}
}

func TestGoldenPCAPSemantic(t *testing.T) {
	root := filepath.Join("..", "..")
	pcap := filepath.Join(root, "captures", "verify-vxlan.pcap")
	goldenPath := filepath.Join("testdata", "golden-verify-vxlan.json")
	pkts, err := capture.ReadPCAP(pcap)
	if err != nil {
		t.Fatal(err)
	}
	raw, err := os.ReadFile(goldenPath)
	if err != nil {
		t.Fatal(err)
	}
	var golden []map[string]any
	if err := json.Unmarshal(raw, &golden); err != nil {
		t.Fatal(err)
	}
	if len(pkts) == 0 {
		t.Fatal("no packets")
	}
	vnis := map[uint32]bool{}
	for _, p := range pkts {
		if p.VNI != nil {
			vnis[*p.VNI] = true
		}
	}
	if !vnis[100] || !vnis[200] {
		t.Fatalf("expected VNI 100 and 200, got %v", vnis)
	}
	found := false
	for _, p := range pkts {
		if p.VNI == nil || *p.VNI != 100 {
			continue
		}
		for _, l := range p.Layers {
			for _, f := range l.Fields {
				if f.Name == "VNI" && f.Offset == 46 && f.Length == 3 {
					found = true
				}
			}
		}
	}
	if !found {
		t.Fatal("VNI field offset/length mismatch vs RFC walkthrough")
	}
	_ = golden
}
