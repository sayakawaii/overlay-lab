package model

// Topology is live lab state assembled from OVSDB / netns / topology.yaml runtime.
type Topology struct {
	Bridges   []Bridge   `json:"bridges"`
	Netns     []string   `json:"netns"`
	Workloads []Workload `json:"workloads,omitempty"`
	Source    string     `json:"source"` // "live" | "runtime-json"
}

type Bridge struct {
	Name  string `json:"name"`
	Ports []Port `json:"ports"`
}

type Port struct {
	Name    string            `json:"name"`
	OfPort  int               `json:"ofport,omitempty"`
	Type    string            `json:"type,omitempty"`
	Options map[string]string `json:"options,omitempty"`
}

type Workload struct {
	Name string `json:"name"`
	Host string `json:"host"`
	IP   string `json:"ip"`
	MAC  string `json:"mac"`
	VNI  int    `json:"vni"`
	NS   string `json:"ns"`
}

type FlowTables struct {
	Bridge    string   `json:"bridge"`
	OpenFlow  []Flow   `json:"openflow"`
	Datapath  []Flow   `json:"datapath"`
	FetchedAt string   `json:"fetched_at"`
}

type Flow struct {
	Raw       string `json:"raw"`
	NPackets  uint64 `json:"n_packets,omitempty"`
	NBytes    uint64 `json:"n_bytes,omitempty"`
	Priority  int    `json:"priority,omitempty"`
	Match     string `json:"match,omitempty"`
	Actions   string `json:"actions,omitempty"`
}

type PacketView struct {
	Timestamp  string         `json:"timestamp"`
	Length     int            `json:"length"`
	Hex        string         `json:"hex"`
	Layers     []Layer        `json:"layers"`
	VNI        *uint32        `json:"vni,omitempty"`
	Summary    string         `json:"summary"`
	Source     string         `json:"source"` // "live" | "pcap:<file>"
}

type Layer struct {
	Name   string       `json:"name"`
	Offset int          `json:"offset"`
	Length int          `json:"length"`
	Fields []Field      `json:"fields"`
}

type Field struct {
	Name        string `json:"name"`
	Value       string `json:"value"`
	Offset      int    `json:"offset"`
	Length      int    `json:"length"`
	Description string `json:"description,omitempty"`
}

type PingRequest struct {
	SrcNS string `json:"src_ns"`
	DstIP string `json:"dst_ip"`
	Count int    `json:"count"`
}

type PingResult struct {
	OK     bool   `json:"ok"`
	Output string `json:"output"`
}
