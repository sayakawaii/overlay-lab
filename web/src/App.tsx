import { useCallback, useEffect, useState } from 'react'
import './App.css'

type Tab = 'topology' | 'flows' | 'inspector'

type DatapathStats = {
  available?: boolean
  note?: string
  [key: string]: unknown
}

type Topology = {
  bridges: { name: string; ports: { name: string; type?: string; ofport?: number; options?: Record<string, string> }[] }[]
  netns: string[]
  workloads?: { name: string; host: string; ip: string; mac: string; vni: number; ns: string }[]
  source: string
}

type Flow = { raw: string; n_packets?: number; n_bytes?: number; match?: string; actions?: string; priority?: number }
type FlowTables = { bridge: string; openflow: Flow[]; datapath: Flow[]; fetched_at: string }

type Field = { name: string; value: string; offset: number; length: number; description?: string }
type Layer = { name: string; offset: number; length: number; fields: Field[] }
type PacketView = {
  timestamp: string
  length: number
  hex: string
  layers: Layer[]
  vni?: number
  summary: string
  source: string
}

async function getJSON<T>(path: string, init?: RequestInit): Promise<T> {
  const r = await fetch(path, init)
  if (!r.ok) throw new Error(`${path}: ${r.status}`)
  return r.json()
}

export default function App() {
  const [tab, setTab] = useState<Tab>('topology')
  return (
    <div className="app">
      <header className="header">
        <div>
          <h1>overlay-lab</h1>
          <p className="sub">C libvxlan decoder · OvS / vxlanfwd console — no mock data</p>
        </div>
        <nav>
          {([
            ['topology', 'Topology'],
            ['flows', 'Flow tables'],
            ['inspector', 'Byte inspector'],
          ] as const).map(([id, label]) => (
            <button key={id} className={tab === id ? 'active' : ''} onClick={() => setTab(id)}>
              {label}
            </button>
          ))}
        </nav>
      </header>
      <main>
        {tab === 'topology' && <TopologyView />}
        {tab === 'flows' && <FlowsView />}
        {tab === 'inspector' && <InspectorView />}
      </main>
    </div>
  )
}

function TopologyView() {
  const [topo, setTopo] = useState<Topology | null>(null)
  const [stats, setStats] = useState<DatapathStats | null>(null)
  const [err, setErr] = useState('')

  const refresh = useCallback(() => {
    getJSON<Topology>('/api/topology')
      .then(setTopo)
      .catch((e) => setErr(String(e)))
    getJSON<DatapathStats>('/api/datapath/stats')
      .then(setStats)
      .catch(() => setStats(null))
  }, [])

  useEffect(() => {
    refresh()
    const t = setInterval(refresh, 3000)
    return () => clearInterval(t)
  }, [refresh])

  const workloads = topo?.workloads ?? []
  const left = workloads.filter((w) => w.host === 'h1')
  const right = workloads.filter((w) => w.host === 'h2')
  const fwdFiles = stats
    ? Object.entries(stats).filter(([k]) => k.startsWith('vxlanfwd-') && k.endsWith('.json'))
    : []

  return (
    <section className="panel">
      <div className="toolbar">
        <span>source: {topo?.source ?? '…'}</span>
        <button onClick={refresh}>Refresh</button>
      </div>
      {err && <p className="error">{err}</p>}
      <div className="fwd-stats">
        <strong>vxlanfwd stats</strong>
        {!stats?.available && <span className="muted"> — {String(stats?.note ?? 'unavailable')}</span>}
        {fwdFiles.map(([name, val]) => (
          <pre key={name} className="log">{name}: {JSON.stringify(val)}</pre>
        ))}
      </div>
      <svg className="topo-svg" viewBox="0 0 900 320" role="img" aria-label="Live overlay topology">
        <defs>
          <marker id="arrow" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse">
            <path d="M 0 0 L 10 5 L 0 10 z" fill="#2f5d50" />
          </marker>
        </defs>
        {/* bridges */}
        <rect x="180" y="130" width="140" height="60" fill="#e8f0ea" stroke="#3d5a4c" />
        <text x="250" y="165" textAnchor="middle" fontSize="14">br-h1</text>
        <rect x="580" y="130" width="140" height="60" fill="#e8f0ea" stroke="#3d5a4c" />
        <text x="650" y="165" textAnchor="middle" fontSize="14">br-h2</text>
        {/* vxlan */}
        <rect x="210" y="220" width="80" height="40" fill="#dfe8f5" stroke="#4a6fa5" />
        <text x="250" y="245" textAnchor="middle" fontSize="11">vxlan-h1</text>
        <rect x="610" y="220" width="80" height="40" fill="#dfe8f5" stroke="#4a6fa5" />
        <text x="650" y="245" textAnchor="middle" fontSize="11">vxlan-h2</text>
        <line x1="250" y1="190" x2="250" y2="220" stroke="#2f5d50" />
        <line x1="650" y1="190" x2="650" y2="220" stroke="#2f5d50" />
        <line x1="290" y1="240" x2="610" y2="240" stroke="#2f5d50" strokeDasharray="4 3" markerEnd="url(#arrow)" />
        <text x="450" y="230" textAnchor="middle" fontSize="11" fill="#2f5d50">UDP 4789 · key=flow</text>
        {/* workloads */}
        {left.map((w, i) => {
          const x = 40
          const y = 40 + i * 70
          return (
            <g key={w.name}>
              <rect x={x} y={y} width="120" height="50" fill={w.vni === 100 ? '#f5e6d8' : '#e6dff5'} stroke="#666" />
              <text x={x + 60} y={y + 20} textAnchor="middle" fontSize="11">{w.ns}</text>
              <text x={x + 60} y={y + 36} textAnchor="middle" fontSize="10">{w.ip} · VNI {w.vni}</text>
              <line x1={x + 120} y1={y + 25} x2="180" y2="160" stroke="#666" />
            </g>
          )
        })}
        {right.map((w, i) => {
          const x = 740
          const y = 40 + i * 70
          return (
            <g key={w.name}>
              <rect x={x} y={y} width="120" height="50" fill={w.vni === 100 ? '#f5e6d8' : '#e6dff5'} stroke="#666" />
              <text x={x + 60} y={y + 20} textAnchor="middle" fontSize="11">{w.ns}</text>
              <text x={x + 60} y={y + 36} textAnchor="middle" fontSize="10">{w.ip} · VNI {w.vni}</text>
              <line x1={x} y1={y + 25} x2="720" y2="160" stroke="#666" />
            </g>
          )
        })}
      </svg>
      {topo && (
        <div className="meta-grid">
          <div>
            <h3>Bridges (live)</h3>
            <ul>
              {topo.bridges.map((b) => (
                <li key={b.name}>
                  <strong>{b.name}</strong>
                  <ul>
                    {b.ports.map((p) => (
                      <li key={p.name}>
                        {p.name}
                        {p.type ? ` (${p.type})` : ''}
                        {p.options?.key ? ` key=${p.options.key}` : ''}
                        {p.options?.local_ip ? ` ${p.options.local_ip}→${p.options.remote_ip}` : ''}
                      </li>
                    ))}
                  </ul>
                </li>
              ))}
            </ul>
          </div>
          <div>
            <h3>Netns</h3>
            <ul>{topo.netns.map((n) => <li key={n}>{n}</li>)}</ul>
          </div>
        </div>
      )}
    </section>
  )
}

function FlowsView() {
  const [bridge, setBridge] = useState('br-h1')
  const [tables, setTables] = useState<FlowTables | null>(null)
  const [log, setLog] = useState('')
  const [err, setErr] = useState('')

  useEffect(() => {
    const proto = location.protocol === 'https:' ? 'wss' : 'ws'
    const ws = new WebSocket(`${proto}://${location.host}/api/ws/flows?bridge=${bridge}`)
    ws.onmessage = (ev) => {
      try {
        setTables(JSON.parse(ev.data))
      } catch {
        /* ignore */
      }
    }
    ws.onerror = () => setErr('websocket error — is make up done?')
    return () => ws.close()
  }, [bridge])

  const clearAndPing = async () => {
    setLog('clearing datapath cache…')
    await getJSON('/api/datapath/clear', { method: 'POST' })
    setLog('datapath cleared — pinging ns-a1 → 10.0.0.2 (watch megaflow appear)')
    const res = await getJSON<{ ok: boolean; output: string }>('/api/ping', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ src_ns: 'ns-a1', dst_ip: '10.0.0.2', count: 5 }),
    })
    setLog(res.output)
  }

  return (
    <section className="panel">
      <div className="toolbar">
        <label>
          Bridge{' '}
          <select value={bridge} onChange={(e) => setBridge(e.target.value)}>
            <option value="br-h1">br-h1</option>
            <option value="br-h2">br-h2</option>
          </select>
        </label>
        <button onClick={clearAndPing}>Clear datapath + ping</button>
        <span className="muted">{tables?.fetched_at}</span>
      </div>
      {err && <p className="error">{err}</p>}
      {log && <pre className="log">{log}</pre>}
      <div className="split">
        <div>
          <h3>OpenFlow (ovs-ofctl)</h3>
          <FlowList flows={tables?.openflow ?? []} />
        </div>
        <div>
          <h3>Datapath cache (dpctl)</h3>
          <FlowList flows={tables?.datapath ?? []} />
        </div>
      </div>
    </section>
  )
}

function FlowList({ flows }: { flows: Flow[] }) {
  if (!flows.length) return <p className="muted">No flows (empty cache or bridge down).</p>
  return (
    <ul className="flow-list">
      {flows.map((f, i) => (
        <li key={i}>
          <div className="counters">
            pkts={f.n_packets ?? 0} · bytes={f.n_bytes ?? 0}
            {f.priority != null ? ` · prio=${f.priority}` : ''}
          </div>
          <code>{f.raw}</code>
        </li>
      ))}
    </ul>
  )
}

function InspectorView() {
  const [pcaps, setPcaps] = useState<string[]>([])
  const [packets, setPackets] = useState<PacketView[]>([])
  const [selected, setSelected] = useState<PacketView | null>(null)
  const [hi, setHi] = useState<{ offset: number; length: number } | null>(null)
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)

  useEffect(() => {
    getJSON<string[]>('/api/capture/pcaps').then(setPcaps).catch((e) => setErr(String(e)))
  }, [])

  const loadPcap = async (file: string) => {
    setErr('')
    const pkts = await getJSON<PacketView[]>(`/api/capture/pcap?file=${encodeURIComponent(file)}`)
    setPackets(pkts)
    setSelected(pkts[0] ?? null)
    setHi(null)
  }

  const liveCapture = async () => {
    setErr('')
    setBusy(true)
    try {
      await getJSON('/api/ping', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ src_ns: 'ns-a1', dst_ip: '10.0.0.2', count: 3 }),
      }).catch(() => null)
      const pkts = await getJSON<PacketView[]>('/api/capture/live?iface=lo')
      setPackets(pkts)
      setSelected(pkts[0] ?? null)
    } catch (e) {
      setErr(String(e))
    } finally {
      setBusy(false)
    }
  }

  return (
    <section className="panel">
      <div className="toolbar">
        <button disabled={busy} onClick={liveCapture}>
          {busy ? 'Capturing…' : 'Live capture (lo :4789)'}
        </button>
        <label>
          Offline pcap{' '}
          <select defaultValue="" onChange={(e) => e.target.value && loadPcap(e.target.value)}>
            <option value="" disabled>
              choose…
            </option>
            {pcaps.map((p) => (
              <option key={p} value={p}>
                {p}
              </option>
            ))}
          </select>
        </label>
      </div>
      {err && <p className="error">{err}</p>}
      <div className="split inspector">
        <div>
          <h3>Packets ({packets.length})</h3>
          <ul className="pkt-list">
            {packets.map((p, i) => (
              <li
                key={i}
                className={selected === p ? 'active' : ''}
                onClick={() => {
                  setSelected(p)
                  setHi(null)
                }}
              >
                <span className="vni">{p.vni != null ? `VNI ${p.vni}` : '—'}</span>
                <span>{p.summary.slice(0, 80)}</span>
                <span className="muted">{p.source}</span>
              </li>
            ))}
          </ul>
        </div>
        <div>
          {selected ? (
            <>
              <HexGrid hex={selected.hex} highlight={hi} />
              <h3>Layers (RFC 7348 for VXLAN)</h3>
              {selected.layers.map((layer, i) => (
                <div key={i} className="layer">
                  <h4>
                    {layer.name}{' '}
                    <span className="muted">
                      off={layer.offset} len={layer.length}
                    </span>
                  </h4>
                  <ul>
                    {(layer.fields ?? []).map((f, j) => (
                      <li
                        key={j}
                        className="field"
                        onClick={() => setHi({ offset: f.offset, length: f.length })}
                        onMouseEnter={() => setHi({ offset: f.offset, length: f.length })}
                      >
                        <strong>{f.name}</strong>= {f.value}
                        {f.description ? <em> — {f.description}</em> : null}
                      </li>
                    ))}
                  </ul>
                </div>
              ))}
            </>
          ) : (
            <p className="muted">Select a packet or load a real pcap from captures/.</p>
          )}
        </div>
      </div>
    </section>
  )
}

function HexGrid({ hex, highlight }: { hex: string; highlight: { offset: number; length: number } | null }) {
  const bytes: string[] = []
  for (let i = 0; i < hex.length; i += 2) bytes.push(hex.slice(i, i + 2))
  return (
    <div className="hex-grid" title="Click a field to highlight bytes">
      {bytes.map((b, i) => {
        const on = highlight && i >= highlight.offset && i < highlight.offset + highlight.length
        return (
          <span key={i} className={on ? 'hi' : ''}>
            {b}
          </span>
        )
      })}
    </div>
  )
}
