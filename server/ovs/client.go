package ovs

import (
	"bufio"
	"bytes"
	"encoding/json"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/sayakawaii/overlay-lab/server/model"
)

const defaultDBSock = "/var/run/openvswitch/db.sock"

// Client gathers live OvS state. Prefer OVSDB JSON-RPC; fall back to ovs-vsctl.
type Client struct {
	DBSock string
	Root   string
}

func New(root string) *Client {
	return &Client{DBSock: defaultDBSock, Root: root}
}

func (c *Client) Topology() (model.Topology, error) {
	topo := model.Topology{Source: "live"}
	bridges, err := c.listBridges()
	if err != nil {
		return topo, err
	}
	for _, br := range bridges {
		ports, err := c.listPorts(br)
		if err != nil {
			return topo, err
		}
		topo.Bridges = append(topo.Bridges, model.Bridge{Name: br, Ports: ports})
	}
	topo.Netns = listNetns()
	if wl, err := loadRuntimeWorkloads(c.Root); err == nil {
		topo.Workloads = wl
		topo.Source = "live+runtime-json"
	}
	return topo, nil
}

func (c *Client) FlowTables(bridge string) (model.FlowTables, error) {
	ft := model.FlowTables{Bridge: bridge, FetchedAt: time.Now().UTC().Format(time.RFC3339Nano)}
	of, err := dumpOpenFlow(bridge)
	if err != nil {
		return ft, err
	}
	ft.OpenFlow = of
	dp, err := dumpDatapath()
	if err != nil {
		// datapath may be empty shortly after del-flows; still return OF
		ft.Datapath = nil
	} else {
		ft.Datapath = dp
	}
	return ft, nil
}

func (c *Client) Bridges() ([]string, error) {
	return c.listBridges()
}

func (c *Client) ClearDatapath() error {
	cmd := exec.Command("ovs-appctl", "dpctl/del-flows")
	out, err := cmd.CombinedOutput()
	if err != nil {
		return fmt.Errorf("dpctl/del-flows: %w (%s)", err, bytes.TrimSpace(out))
	}
	return nil
}

func (c *Client) Ping(srcNS, dstIP string, count int) (model.PingResult, error) {
	if count <= 0 {
		count = 3
	}
	if !safeIdent(srcNS) || !safeIP(dstIP) {
		return model.PingResult{}, fmt.Errorf("invalid ping args")
	}
	cmd := exec.Command("ip", "netns", "exec", srcNS, "ping", "-c", strconv.Itoa(count), "-W", "1", "-i", "0.2", dstIP)
	out, err := cmd.CombinedOutput()
	return model.PingResult{OK: err == nil, Output: string(out)}, nil
}

func safeIdent(s string) bool {
	ok, _ := regexp.MatchString(`^[a-zA-Z0-9_-]+$`, s)
	return ok
}

func safeIP(s string) bool {
	return net.ParseIP(s) != nil
}

func (c *Client) listBridges() ([]string, error) {
	// OVSDB first
	if names, err := c.ovsdbListBridgeNames(); err == nil && len(names) > 0 {
		return names, nil
	}
	out, err := exec.Command("ovs-vsctl", "list-br").Output()
	if err != nil {
		return nil, err
	}
	var names []string
	for _, line := range strings.Split(strings.TrimSpace(string(out)), "\n") {
		line = strings.TrimSpace(line)
		if line != "" {
			names = append(names, line)
		}
	}
	return names, nil
}

func (c *Client) listPorts(bridge string) ([]model.Port, error) {
	out, err := exec.Command("ovs-vsctl", "list-ports", bridge).Output()
	if err != nil {
		return nil, err
	}
	var ports []model.Port
	for _, name := range strings.Split(strings.TrimSpace(string(out)), "\n") {
		name = strings.TrimSpace(name)
		if name == "" {
			continue
		}
		p := model.Port{Name: name}
		if ofp, err := exec.Command("ovs-vsctl", "get", "Interface", name, "ofport").Output(); err == nil {
			if n, err := strconv.Atoi(strings.TrimSpace(string(ofp))); err == nil {
				p.OfPort = n
			}
		}
		if typ, err := exec.Command("ovs-vsctl", "get", "Interface", name, "type").Output(); err == nil {
			p.Type = strings.Trim(strings.TrimSpace(string(typ)), "\"")
		}
		if opts, err := exec.Command("ovs-vsctl", "get", "Interface", name, "options").Output(); err == nil {
			p.Options = parseOVSMap(string(opts))
		}
		ports = append(ports, p)
	}
	return ports, nil
}

func parseOVSMap(s string) map[string]string {
	s = strings.TrimSpace(s)
	s = strings.TrimPrefix(s, "{")
	s = strings.TrimSuffix(s, "}")
	out := map[string]string{}
	if s == "" {
		return out
	}
	// key=value pairs separated by ", "
	re := regexp.MustCompile(`([A-Za-z0-9_]+)=([^,}]+)`)
	for _, m := range re.FindAllStringSubmatch(s, -1) {
		out[m[1]] = strings.Trim(m[2], "\"")
	}
	return out
}

func listNetns() []string {
	out, err := exec.Command("ip", "netns", "list").Output()
	if err != nil {
		return nil
	}
	var ns []string
	sc := bufio.NewScanner(bytes.NewReader(out))
	for sc.Scan() {
		fields := strings.Fields(sc.Text())
		if len(fields) > 0 {
			ns = append(ns, fields[0])
		}
	}
	return ns
}

func loadRuntimeWorkloads(root string) ([]model.Workload, error) {
	path := filepath.Join(root, "lab", ".runtime", "topology.json")
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var raw map[string]any
	if err := json.Unmarshal(b, &raw); err != nil {
		return nil, err
	}
	tenants, _ := raw["tenants"].([]any)
	var wls []model.Workload
	for _, t := range tenants {
		tm, _ := t.(map[string]any)
		vni := int(asFloat(tm["vni"]))
		workloads, _ := tm["workloads"].([]any)
		for _, w := range workloads {
			wm, _ := w.(map[string]any)
			name, _ := wm["name"].(string)
			host, _ := wm["host"].(string)
			ip, _ := wm["ip"].(string)
			mac, _ := wm["mac"].(string)
			wls = append(wls, model.Workload{
				Name: name, Host: host, IP: ip, MAC: mac, VNI: vni, NS: "ns-" + name,
			})
		}
	}
	return wls, nil
}

func asFloat(v any) float64 {
	switch t := v.(type) {
	case float64:
		return t
	case int:
		return float64(t)
	default:
		return 0
	}
}

var (
	rePackets = regexp.MustCompile(`n_packets=(\d+)`)
	reBytes   = regexp.MustCompile(`n_bytes=(\d+)`)
	rePrio    = regexp.MustCompile(`priority=(\d+)`)
)

func dumpOpenFlow(bridge string) ([]model.Flow, error) {
	out, err := exec.Command("ovs-ofctl", "-O", "OpenFlow13", "dump-flows", bridge).Output()
	if err != nil {
		return nil, err
	}
	var flows []model.Flow
	for _, line := range strings.Split(string(out), "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "OFPST") {
			continue
		}
		flows = append(flows, parseFlowLine(line))
	}
	return flows, nil
}

func dumpDatapath() ([]model.Flow, error) {
	out, err := exec.Command("ovs-appctl", "dpctl/dump-flows").Output()
	if err != nil {
		return nil, err
	}
	var flows []model.Flow
	for _, line := range strings.Split(string(out), "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		flows = append(flows, parseFlowLine(line))
	}
	return flows, nil
}

func parseFlowLine(line string) model.Flow {
	f := model.Flow{Raw: line}
	if m := rePackets.FindStringSubmatch(line); len(m) == 2 {
		f.NPackets, _ = strconv.ParseUint(m[1], 10, 64)
	}
	if m := reBytes.FindStringSubmatch(line); len(m) == 2 {
		f.NBytes, _ = strconv.ParseUint(m[1], 10, 64)
	}
	if m := rePrio.FindStringSubmatch(line); len(m) == 2 {
		f.Priority, _ = strconv.Atoi(m[1])
	}
	if i := strings.Index(line, "actions="); i >= 0 {
		f.Actions = strings.TrimSpace(line[i+len("actions="):])
		f.Match = strings.TrimSpace(line[:i])
	} else {
		f.Match = line
	}
	return f
}

// Minimal OVSDB list of Bridge names via JSON-RPC unix socket.
func (c *Client) ovsdbListBridgeNames() ([]string, error) {
	conn, err := net.DialTimeout("unix", c.DBSock, 2*time.Second)
	if err != nil {
		return nil, err
	}
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(3 * time.Second))

	req := map[string]any{
		"method": "transact",
		"params": []any{
			"Open_vSwitch",
			map[string]any{
				"op":      "select",
				"table":   "Bridge",
				"where":   []any{},
				"columns": []string{"name"},
			},
		},
		"id": 1,
	}
	enc := json.NewEncoder(conn)
	if err := enc.Encode(req); err != nil {
		return nil, err
	}
	var resp struct {
		Result []struct {
			Rows []struct {
				Name string `json:"name"`
			} `json:"rows"`
		} `json:"result"`
		Error any `json:"error"`
	}
	dec := json.NewDecoder(conn)
	if err := dec.Decode(&resp); err != nil {
		return nil, err
	}
	if resp.Error != nil {
		return nil, fmt.Errorf("ovsdb error: %v", resp.Error)
	}
	var names []string
	if len(resp.Result) > 0 {
		for _, row := range resp.Result[0].Rows {
			if row.Name != "" {
				names = append(names, row.Name)
			}
		}
	}
	return names, nil
}
