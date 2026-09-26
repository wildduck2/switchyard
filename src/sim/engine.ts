import { BALANCER_BY_ID, type BalancerContext } from "./algorithms"
import { INSTANCE_TYPES, PATTERNS, patternAt, RELEASES } from "./catalog"
import {
  ANALYSIS,
  BOOT,
  CTRL_EVERY,
  EVICT,
  FORECAST_H,
  GRACE,
  HC_EVERY,
  HC_RISE,
  HOP,
  HPA_EVERY,
  HPA_LEAD,
  HPA_STABILIZE,
  MAXNODES,
  MAXPODS,
  NCLIENTS,
  NODE_BOOT,
  NODE_IDLE,
  NODE_PROVISION,
  OUTLIER_CONSEC,
  OUTLIER_EJECT,
  QMAX,
  QMEM,
  RATE_KEEP,
  RESTART,
  TIMEOUT,
  TL_EVERY,
  TL_SPAN,
  TL_WIN,
  VNODES,
  WIN,
  ZONES,
} from "./constants"
import { forecast } from "./forecast"
import type {
  DbConfig,
  DownReason,
  EventLevel,
  ForecastPoint,
  HpaConfig,
  InstanceTypeId,
  LogEvent,
  Migration,
  Node,
  PatternId,
  Pod,
  PodState,
  PodTemplate,
  RatePoint,
  ReleaseQuality,
  Req,
  ResilienceConfig,
  Rollout,
  RunningMigration,
  SimConfig,
  SimHooks,
  Strategy,
  TimelinePoint,
  TopologyMove,
  Version,
  Workload,
  WorkloadId,
} from "./types"
import { byNum, clamp, h32, Heap, mulberry32, quantile } from "./util"
import { WORKLOADS } from "./workloads"

type ReqEventType = "arr" | "retry" | "recv" | "io" | "dbq" | "resp" | "timeout"
type SimEvent = { t: number; s: number } & (
  | { type: ReqEventType; req: Req }
  | { type: "ps"; pod: Pod; v: number }
  | { type: "hc" | "tl" | "ctrl" | "hpa" | "tick" }
  | { type: "fn"; fn: (sim: Sim) => void }
)
type EventBody = SimEvent extends infer E ? (E extends SimEvent ? Omit<E, "t" | "s"> : never) : never

interface RingEntry {
  h: number
  pod: Pod
}

export interface ResponseRecord {
  t: number
  lat: number
  code: number
  slot: number
  uid: number
  ver: number
}

const SUFFIX_CHARS = "bcdfghjklmnpqrstvwxz2456789"

/**
 * Discrete-event model of a small Kubernetes deployment behind a load balancer.
 *
 * Pods run on nodes spread across zones. A pod runs `workers` requests at
 * once; each running request may read from a shared database (unless the
 * cache hits), then needs CPU, shared across the pod's vCPUs. Extra requests
 * queue (up to QMAX, then 503). Memory grows with running requests, and past
 * the limit the pod is OOMKilled and restarts.
 *
 * A deployment controller keeps the desired replica count, schedules pods onto
 * nodes, and runs rolling, canary and blue/green rollouts with automatic
 * rollback. The HPA scales on CPU, optionally ahead of a traffic forecast. The
 * cluster autoscaler adds nodes when pods cannot be scheduled.
 */
export class Sim implements BalancerContext {
  t = 0
  alg: string
  rps: number
  pattern: PatternId
  skew: number
  wl: Workload
  replicas: number
  hpa: HpaConfig
  hpaDesired: number
  hpaInfo = { util: 0, reactive: 0, predictive: 0 }
  res: ResilienceConfig
  dbCfg: DbConfig
  autoscaler: boolean
  nodeType: InstanceTypeId

  pods: Pod[] = []
  nodes: Node[] = []
  downZones = new Set<string>()
  versions: Version[] = []
  current!: Version
  rollout: Rollout | null = null
  history: Rollout[] = []
  migration: RunningMigration | null = null
  migrationsRun = new Set<string>()

  dbActive = 0
  dbWaiting: Req[] = []
  dbSlowUntil = 0
  dbLat: { t: number; lat: number }[] = []

  ring: RingEntry[] = []
  clientHash = new Uint32Array(NCLIENTS)
  zipf = new Float64Array(NCLIENTS)

  resp: ResponseRecord[] = []
  timeline: TimelinePoint[] = []
  rates: RatePoint[] = []
  rateHist: number[] = []
  forecast: ForecastPoint[] = []
  markers: { t: number; label: string }[] = []
  log: LogEvent[] = []
  lastMove: TopologyMove | null = null
  counters = { requests: 0, attempts: 0, retries: 0, limited: 0, shed: 0, ejections: 0 }
  restarts = 0
  ooms = 0
  lookahead = 0
  all: { lat: number[]; err: number; n: number } | null = null
  warm = 0

  private q = new Heap<SimEvent>()
  private seq = 0
  private counter = 0
  private spare: number | null = null
  private rngArr: () => number
  private rngAlg: () => number
  private rngMisc: () => number
  private hooks: SimHooks | null
  private live: boolean
  private pending: Req[] = []
  private horizon = 0
  private nextReq = 1
  private nextUid = 1
  private nextNode = 1
  private nextRollout = 1
  private ringH = new Uint32Array(0)
  private ringMap = new Int32Array(NCLIENTS)
  private modMap = new Int32Array(NCLIENTS)
  private tokens = 0
  private lastRefill = 0
  private secArrivals = 0
  private hpaRecs: { t: number; n: number }[] = []
  private qfullLogged = new Map<number, number>()

  constructor(cfg: SimConfig, seed: number, hooks: SimHooks | null = null) {
    this.rngArr = mulberry32(seed)
    this.rngAlg = mulberry32((seed ^ 0x9e3779b9) >>> 0)
    this.rngMisc = mulberry32((seed ^ 0x5bd1e995) >>> 0)
    this.hooks = hooks
    this.live = !!hooks
    this.alg = cfg.alg
    this.rps = cfg.rps
    this.pattern = cfg.pattern
    this.skew = cfg.skew
    this.wl = WORKLOADS[cfg.wl]
    this.replicas = cfg.replicas
    this.hpa = { ...cfg.hpa }
    this.hpaDesired = clamp(cfg.replicas, cfg.hpa.min, cfg.hpa.max)
    this.res = { ...cfg.resilience }
    this.dbCfg = { ...cfg.db }
    this.autoscaler = cfg.cluster.autoscaler
    this.nodeType = cfg.cluster.nodeType
    this.tokens = cfg.resilience.rateLimit

    for (let i = 0; i < NCLIENTS; i++) this.clientHash[i] = h32(`client-${i}`)
    this.buildZipf()

    for (const spec of cfg.cluster.nodes) {
      const n = this.mkNode(spec.zone, spec.type, true)
      n.speed = spec.speed ?? 1
    }
    this.current = this.mkVersion("v1.4.0", "healthy", cfg.template)
    const want = this.desired()
    for (let i = 0; i < want; i++) {
      const p = this.createPod(this.current)
      if (this.schedule(p)) {
        p.down = false
        p.reason = null
        p.healthy = true
      }
    }
    this.buildRing()
    this.ringMap = this.mapRing()
    this.modMap = this.mapMod()

    this.push(HC_EVERY, { type: "hc" })
    this.push(CTRL_EVERY, { type: "ctrl" })
    this.push(HPA_EVERY, { type: "hpa" })
    this.push(1000, { type: "tick" })
    this.push(TL_EVERY, { type: "tl" })
  }

  /* ================= BalancerContext ================= */
  next() {
    return this.counter++
  }
  random() {
    return this.rngAlg()
  }
  ringLookup(clientKey: number): Pod | null {
    const kh = this.clientHash[clientKey]
    const H = this.ringH
    const N = H.length
    let lo = 0
    let hi = N
    while (lo < hi) {
      const m = (lo + hi) >> 1
      if (H[m] < kh) lo = m + 1
      else hi = m
    }
    for (let k = 0; k < N; k++) {
      const p = this.ring[(lo + k) % N].pod
      if (this.routable(p)) return p
    }
    return null
  }

  /* ================= queries ================= */
  get workloadId(): WorkloadId {
    return this.wl.id
  }
  /** in the balancer pool: healthy, not terminating, not a blue/green standby */
  inPool(p: Pod) {
    return p.healthy && !p.removed && !p.standby
  }
  routable(p: Pod) {
    return this.inPool(p) && p.ejectedUntil <= this.t
  }
  eligible() {
    const pool = this.pods.filter((p) => this.inPool(p))
    const ok = pool.filter((p) => p.ejectedUntil <= this.t)
    // panic threshold: ignore ejections when they would empty half the pool
    return ok.length * 2 >= pool.length ? ok : pool
  }
  cap(p: Pod) {
    return p.vcpu * (p.node?.speed ?? 1)
  }
  memUsed(p: Pod) {
    return p.down ? 0 : this.wl.base + p.leak + p.active.size * this.wl.mem + p.queue.length * QMEM
  }
  podState(p: Pod): PodState {
    if (p.removed) return "terminating"
    if (p.down) {
      if (p.reason === "pending") return "pending"
      if (p.reason === "boot") return "starting"
      if (p.reason === "oom") return "oom"
      if (p.reason === "node") return "lost"
      return "error"
    }
    if (!p.healthy) return "starting"
    return p.standby ? "standby" : "running"
  }
  cpu(p: Pod, samples = 12) {
    const u = p.cpuUtil
    if (!u.length || p.down) return 0
    const k = Math.min(samples, u.length)
    let s = 0
    for (let i = u.length - k; i < u.length; i++) s += u[i]
    return s / k
  }
  /** req/s one pod of this version serves at 100% CPU */
  perPod(v: Version = this.current) {
    return (v.template.vcpu * 1000) / (this.wl.cpu * RELEASES[v.quality].cpuMult)
  }
  capacity() {
    let c = 0
    for (const p of this.pods) if (this.inPool(p) && !p.down) c += (this.cap(p) * 1000) / (this.wl.cpu * RELEASES[p.version.quality].cpuMult)
    return c
  }
  rateAt(t: number) {
    return this.rps * patternAt(this.pattern, t / 1000)
  }
  desired() {
    return this.hpa.enabled ? this.hpaDesired : this.replicas
  }
  costPerHour() {
    return this.nodes.reduce((s, n) => s + n.type.price, 0)
  }
  dbSlowFactor() {
    let f = this.t < this.dbSlowUntil ? 5 : 1
    if (this.migration) f *= this.migration.m.slow
    return f
  }
  nodeUsage(n: Node) {
    let cpu = 0
    let mem = 0
    for (const p of this.pods) if (p.node === n) {
      cpu += p.vcpu
      mem += p.memLimit
    }
    return { cpu, mem }
  }
  /** error rate, p99 and sample count per version over the last `ms` */
  versionStats(ms = 8000) {
    const from = this.t - ms
    const m = new Map<number, { lat: number[]; err: number; n: number }>()
    for (let i = this.resp.length - 1; i >= 0; i--) {
      const r = this.resp[i]
      if (r.t < from) break
      if (r.ver < 0) continue
      let s = m.get(r.ver)
      if (!s) m.set(r.ver, (s = { lat: [], err: 0, n: 0 }))
      s.n++
      if (r.code === 200) s.lat.push(r.lat)
      else s.err++
    }
    const out = new Map<number, { p99: number; err: number; n: number }>()
    for (const [k, s] of m) {
      s.lat.sort(byNum)
      out.set(k, { p99: quantile(s.lat, 0.99), err: s.n ? s.err / s.n : 0, n: s.n })
    }
    return out
  }

  /* ================= controls ================= */
  setRate(r: number) {
    this.rps = r
    this.resetArrivals()
  }
  setPattern(p: PatternId) {
    this.pattern = p
    this.resetArrivals()
    this.logEvent("info", `Traffic pattern set to ${PATTERNS[p].label.toLowerCase()}`)
  }
  setSkew(s: number) {
    this.skew = s
    this.buildZipf()
  }
  setAlg(a: string) {
    if (a === this.alg) return
    this.alg = a
    this.mark(BALANCER_BY_ID[a]?.short ?? a)
  }
  setReplicas(n: number) {
    this.replicas = clamp(n, 1, MAXPODS)
    if (!this.hpa.enabled) this.logEvent("info", `Scaled deployment api to ${this.replicas} replicas`)
  }
  setHpa(h: Partial<HpaConfig>) {
    const was = this.hpa.enabled
    this.hpa = { ...this.hpa, ...h }
    if (h.enabled && !was) {
      this.hpaDesired = clamp(this.livePods().length, this.hpa.min, this.hpa.max)
      this.hpaRecs = []
      this.logEvent("info", `HPA enabled: target ${Math.round(this.hpa.target * 100)}% CPU, ${this.hpa.min} to ${this.hpa.max} pods`)
    }
    if (h.enabled === false && was) {
      this.replicas = this.hpaDesired
      this.logEvent("info", "HPA disabled")
    }
    this.hpaDesired = clamp(this.hpaDesired, this.hpa.min, this.hpa.max)
  }
  setResilience(r: Partial<ResilienceConfig>) {
    this.res = { ...this.res, ...r }
    this.tokens = Math.min(this.tokens, this.bucketSize())
  }
  setDb(d: Partial<DbConfig>) {
    this.dbCfg = { ...this.dbCfg, ...d }
    this.pumpDb()
  }
  setClusterAutoscaler(on: boolean) {
    this.autoscaler = on
    this.logEvent("info", `Cluster autoscaler ${on ? "enabled" : "disabled"}`)
  }
  setNodeType(t: InstanceTypeId) {
    this.nodeType = t
  }
  slowDb(ms = 15000) {
    this.dbSlowUntil = this.t + ms
    this.logEvent("warning", `Database degraded: queries 5× slower for ${Math.round(ms / 1000)} s`)
    this.mark("DB slow")
  }
  runMigration(m: Migration) {
    if (this.migration) return
    this.migration = { m, start: this.t, end: this.t + m.duration }
    this.logEvent(m.lockMs > 1000 ? "warning" : "info", `Migration ${m.id} started${m.lockMs ? `, locking orders for ${(m.lockMs / 1000).toFixed(1)} s` : ""}`)
    this.mark(m.id.slice(0, 4))
    this.push(this.t + m.duration, {
      type: "fn",
      fn: (S) => {
        S.migration = null
        S.migrationsRun.add(m.id)
        S.logEvent("success", `Migration ${m.id} finished`)
        S.pumpDb()
      },
    })
  }
  killPod(p: Pod) {
    this.crash(p, "crash")
  }
  addNode(zone?: string) {
    if (this.nodes.length >= MAXNODES) return
    const z = zone ?? this.pickZoneForNode()
    const n = this.mkNode(z, this.nodeType, false)
    n.provisioning = true
    n.readyAt = this.t + NODE_PROVISION
    this.logEvent("info", `Provisioning node ${n.name} (${n.type.id}) in ${z}`)
    this.push(n.readyAt, {
      type: "fn",
      fn: (S) => {
        if (!S.nodes.includes(n) || S.downZones.has(n.zone)) return
        n.provisioning = false
        n.ready = true
        n.emptySince = S.t
        S.logEvent("success", `Node ${n.name} is Ready`)
      },
    })
  }
  failNode(n: Node, why = "stopped responding") {
    if (!n.ready && !n.provisioning) return
    n.ready = false
    n.provisioning = false
    this.logEvent("error", `Node ${n.name} ${why}; ${this.pods.filter((p) => p.node === n).length} pods lost`)
    for (const p of this.pods) if (p.node === n && !p.down) this.crash(p, "node")
    this.push(this.t + EVICT, {
      type: "fn",
      fn: (S) => {
        const gone = S.pods.filter((p) => p.node === n && !n.ready)
        for (const p of gone) S.purge(p)
        if (gone.length) S.logEvent("info", `Evicted ${gone.length} pods from ${n.name}; rescheduling`)
      },
    })
  }
  recoverNode(n: Node) {
    if (n.ready || n.provisioning || this.downZones.has(n.zone)) return
    n.provisioning = true
    this.push(this.t + NODE_BOOT, {
      type: "fn",
      fn: (S) => {
        if (!S.nodes.includes(n) || S.downZones.has(n.zone)) return
        n.provisioning = false
        n.ready = true
        n.emptySince = S.t
        S.logEvent("success", `Node ${n.name} is Ready again`)
      },
    })
  }
  failZone(z: string) {
    if (this.downZones.has(z)) return
    this.downZones.add(z)
    this.logEvent("error", `Availability zone ${z} is down`)
    this.mark(`${z.slice(-2)} down`)
    for (const n of this.nodes) if (n.zone === z) this.failNode(n, "unreachable (zone outage)")
  }
  recoverZone(z: string) {
    if (!this.downZones.delete(z)) return
    this.logEvent("success", `Availability zone ${z} recovered`)
    for (const n of this.nodes) if (n.zone === z) this.recoverNode(n)
  }
  setNodeSpeed(n: Node, speed: number) {
    const on = this.pods.filter((p) => p.node === n)
    for (const p of on) this.advance(p)
    n.speed = speed
    for (const p of on) this.resched(p)
    this.logEvent(speed < 1 ? "warning" : "info", speed < 1 ? `Noisy neighbour on ${n.name}: CPU at ${Math.round(speed * 100)}%` : `Node ${n.name} CPU back to normal`)
  }

  /** start a rollout to a new revision */
  deploy(opts: { quality?: ReleaseQuality; template?: PodTemplate; strategy: Strategy; autoRollback: boolean }) {
    if (this.rollout && !this.isDone(this.rollout)) return false
    const from = this.current
    const bump = !opts.template
    const to = this.mkVersion(bump ? this.nextSemver(from.id) : from.id, opts.quality ?? from.quality, opts.template ?? from.template)
    this.rollout = {
      id: this.nextRollout++,
      from,
      to,
      strategy: opts.strategy,
      autoRollback: opts.autoRollback,
      state: "progressing",
      step: "Starting",
      progress: 0,
      startedAt: this.t,
      endedAt: null,
      reason: null,
      canaryDone: false,
      switched: false,
      analysisUntil: 0,
    }
    this.history.unshift(this.rollout)
    const label = opts.strategy === "bluegreen" ? "blue/green" : opts.strategy
    this.logEvent("info", `Rollout #${to.revision} started: ${from.id} → ${to.id} (${label})`)
    this.mark(`deploy ${to.id}`)
    return true
  }
  pauseRollout(paused: boolean) {
    const r = this.rollout
    if (!r || this.isDone(r)) return
    if (paused && r.state !== "paused") {
      r.state = "paused"
      this.logEvent("info", `Rollout #${r.to.revision} paused`)
    } else if (!paused && r.state === "paused") {
      r.state = r.analysisUntil > this.t ? "analyzing" : "progressing"
      this.logEvent("info", `Rollout #${r.to.revision} resumed`)
    }
  }
  rollback(reason = "manual rollback") {
    const r = this.rollout
    if (!r || this.isDone(r)) return
    r.state = "rolledback"
    r.reason = reason
    r.endedAt = this.t
    r.step = "Rolled back"
    this.current = r.from
    for (const p of this.pods) {
      if (p.version === r.to && !p.removed) this.terminate(p)
      if (p.version === r.from) p.standby = false
    }
    this.logEvent("error", `Rollout #${r.to.revision} rolled back: ${reason}`)
    this.mark("rollback")
  }

  /** advance the simulation to `until` (sim ms) */
  step(until: number) {
    this.genArrivals(until + this.lookahead)
    for (let e = this.q.peek(); e && e.t <= until; e = this.q.peek()) {
      this.q.pop()
      this.t = e.t
      this.handle(e)
    }
    this.t = until
  }
  at(t: number, fn: (sim: Sim) => void) {
    this.push(t, { type: "fn", fn })
  }
  flush(p: Pod) {
    this.advance(p)
  }
  isDone(r: Rollout) {
    return r.state === "complete" || r.state === "rolledback"
  }
  livePods() {
    return this.pods.filter((p) => !p.removed)
  }

  /* ================= internals: bookkeeping ================= */
  private push(t: number, body: EventBody) {
    this.q.push({ t, s: this.seq++, ...body } as SimEvent)
  }
  logEvent(level: EventLevel, msg: string) {
    if (!this.live) return
    this.log.push({ t: this.t, level, msg })
    if (this.log.length > 250) this.log.splice(0, this.log.length - 250)
  }
  private mark(label: string) {
    if (this.live) this.markers.push({ t: this.t, label })
  }
  private normal() {
    if (this.spare !== null) {
      const s = this.spare
      this.spare = null
      return s
    }
    let u = 0
    while (u === 0) u = this.rngArr()
    const v = this.rngArr()
    const m = Math.sqrt(-2 * Math.log(u))
    this.spare = m * Math.sin(2 * Math.PI * v)
    return m * Math.cos(2 * Math.PI * v)
  }
  private logn(sigma: number) {
    return Math.min(20, Math.exp(-(sigma * sigma) / 2 + sigma * this.normal()))
  }
  private buildZipf() {
    let s = 0
    for (let i = 0; i < NCLIENTS; i++) {
      s += 1 / Math.pow(i + 1, this.skew)
      this.zipf[i] = s
    }
    for (let i = 0; i < NCLIENTS; i++) this.zipf[i] /= s
  }
  private sampleClient() {
    const u = this.rngArr()
    const c = this.zipf
    let lo = 0
    let hi = NCLIENTS - 1
    while (lo < hi) {
      const m = (lo + hi) >> 1
      if (c[m] < u) lo = m + 1
      else hi = m
    }
    return lo
  }
  private rand(chars: string, n: number) {
    let s = ""
    for (let i = 0; i < n; i++) s += chars[Math.floor(this.rngMisc() * chars.length)]
    return s
  }
  private mkVersion(id: string, quality: ReleaseQuality, template: PodTemplate): Version {
    const v: Version = { revision: this.versions.length + 1, id, rs: this.rand("0123456789abcdef", 9), quality, template: { ...template } }
    this.versions.push(v)
    return v
  }
  private nextSemver(id: string) {
    const m = /^v(\d+)\.(\d+)\.(\d+)$/.exec(id)
    if (!m) return `${id}.1`
    return `v${m[1]}.${Number(m[2]) + 1}.0`
  }
  private mkNode(zone: string, type: InstanceTypeId, ready: boolean): Node {
    const it = INSTANCE_TYPES[type]
    const zi = Math.max(0, ZONES.indexOf(zone))
    const n: Node = {
      id: this.nextNode++,
      name: `ip-10-0-${zi * 16 + 1 + Math.floor(this.rngMisc() * 14)}-${10 + Math.floor(this.rngMisc() * 240)}`,
      zone,
      type: it,
      cpu: Math.round(it.vcpu * 0.95 * 100) / 100,
      mem: Math.round(it.mem * 0.9),
      speed: 1,
      ready,
      provisioning: false,
      readyAt: this.t,
      emptySince: this.t,
    }
    this.nodes.push(n)
    return n
  }
  private pickZoneForNode() {
    const zones = ZONES.filter((z) => !this.downZones.has(z))
    const pool = zones.length ? zones : ZONES
    let best = pool[0]
    let bestN = Infinity
    for (const z of pool) {
      const c = this.nodes.filter((n) => n.zone === z).length
      if (c < bestN) {
        best = z
        bestN = c
      }
    }
    return best
  }
  private createPod(v: Version, canary = false): Pod {
    const used = new Set(this.pods.map((p) => p.slot))
    let slot = 0
    while (used.has(slot) && slot < 63) slot++
    const short = this.rand(SUFFIX_CHARS, 5)
    const p: Pod = {
      uid: this.nextUid++,
      slot: slot % MAXPODS,
      name: `api-${v.rs}-${short}`,
      short,
      version: v,
      vcpu: v.template.vcpu,
      memLimit: v.template.mem,
      workers: v.template.workers,
      node: null,
      down: true,
      reason: "pending",
      healthy: false,
      hcPass: 0,
      removed: false,
      standby: false,
      canary,
      active: new Set(),
      queue: [],
      jobs: [],
      V: 0,
      vT: this.t,
      psVer: 0,
      epoch: 0,
      outstanding: 0,
      restarts: 0,
      cpuInt: 0,
      prevCpu: 0,
      cpuUtil: [],
      snap: 0,
      leak: 0,
      createdAt: this.t,
      consecErr: 0,
      ejectedUntil: 0,
      loggedPending: false,
    }
    this.pods.push(p)
    this.buildRing()
    return p
  }
  /** place a pending pod on a node: spread across zones, then least allocated */
  private schedule(p: Pod) {
    let best: Node | null = null
    let bestScore = Infinity
    const zoneCount = new Map<string, number>()
    for (const q of this.pods) if (q !== p && q.node && !q.removed) zoneCount.set(q.node.zone, (zoneCount.get(q.node.zone) ?? 0) + 1)
    for (const n of this.nodes) {
      if (!n.ready) continue
      const u = this.nodeUsage(n)
      if (u.cpu + p.vcpu > n.cpu + 1e-9 || u.mem + p.memLimit > n.mem) continue
      const score = (zoneCount.get(n.zone) ?? 0) * 10 + u.cpu / n.cpu
      if (score < bestScore) {
        bestScore = score
        best = n
      }
    }
    if (!best) {
      if (!p.loggedPending) {
        p.loggedPending = true
        this.logEvent("warning", `Pod ${p.name} is Pending: no node has ${p.vcpu} vCPU and ${p.memLimit} MiB free`)
      }
      return false
    }
    p.node = best
    p.reason = "boot"
    best.emptySince = Infinity
    const ep = p.epoch
    this.push(this.t + BOOT, {
      type: "fn",
      fn: (S) => {
        if (p.epoch === ep && p.down && p.reason === "boot" && !p.removed) {
          p.down = false
          p.reason = null
          p.vT = S.t
          p.hcPass = 0
        }
      },
    })
    return true
  }
  private terminate(p: Pod) {
    if (p.removed) return
    if (p.node === null || p.down) {
      this.purge(p)
      return
    }
    const wasInPool = this.inPool(p)
    p.removed = true
    if (wasInPool) this.topology(`${p.short} terminating`)
    this.push(this.t + GRACE, { type: "fn", fn: (S) => S.purge(p) })
  }
  private purge(p: Pod) {
    const i = this.pods.indexOf(p)
    if (i < 0) return
    this.dropAll(p)
    p.down = true
    p.epoch++
    const wasInPool = this.inPool(p)
    p.removed = true
    this.pods.splice(i, 1)
    if (p.node) {
      const n = p.node
      if (!this.pods.some((q) => q.node === n)) n.emptySince = this.t
    }
    this.buildRing()
    if (wasInPool) this.topology(`${p.short} removed`)
  }

  /* ================= internals: consistent hashing ================= */
  private buildRing() {
    const e: RingEntry[] = []
    for (const pod of this.pods) for (let v = 0; v < VNODES; v++) e.push({ h: h32(`${pod.name}#${v}`), pod })
    e.sort((a, b) => a.h - b.h)
    this.ring = e
    this.ringH = Uint32Array.from(e, (x) => x.h)
  }
  private mapRing() {
    const m = new Int32Array(NCLIENTS)
    for (let i = 0; i < NCLIENTS; i++) m[i] = this.ringLookup(i)?.uid ?? -1
    return m
  }
  private mapMod() {
    const E = this.pods.filter((p) => this.routable(p))
    const m = new Int32Array(NCLIENTS)
    for (let i = 0; i < NCLIENTS; i++) m[i] = E.length ? E[this.clientHash[i] % E.length].uid : -1
    return m
  }
  private topology(label: string) {
    if (!this.live) return
    const r = this.mapRing()
    const m = this.mapMod()
    let rc = 0
    let mc = 0
    for (let i = 0; i < NCLIENTS; i++) {
      if (r[i] !== this.ringMap[i]) rc++
      if (m[i] !== this.modMap[i]) mc++
    }
    this.ringMap = r
    this.modMap = m
    this.lastMove = { label, ring: rc / NCLIENTS, mod: mc / NCLIENTS }
  }

  /* ================= internals: request path ================= */
  private resetArrivals() {
    for (const q of this.pending) q.dead = true
    this.pending = []
    this.horizon = this.t
  }
  private genArrivals(until: number) {
    const lmax = this.rps
    if (lmax <= 0) return
    while (this.horizon <= until) {
      let t = this.horizon
      do {
        t += (-Math.log(1 - this.rngArr()) * 1000) / lmax
      } while (this.rngArr() * lmax >= this.rateAt(t))
      this.horizon = t
      const req: Req = {
        id: this.nextReq++,
        key: this.sampleClient(),
        cpuW: this.logn(0.6),
        ioW: this.logn(0.5),
        tArr: t,
        pod: null,
        lastPod: null,
        code: 0,
        epoch: 0,
        dead: false,
        finished: false,
        tq: false,
        connRetried: false,
        attempt: 0,
        enq: 0,
        cacheHit: this.rngArr() < this.dbCfg.cacheHit,
        locked: false,
        qStart: 0,
        fv: 0,
        st: null,
      }
      req.locked = this.rngArr() < 0.5
      this.push(t, { type: "arr", req })
      if (this.live) {
        this.pending.push(req)
        this.hooks?.incoming(req)
      }
    }
  }
  private handle(e: SimEvent) {
    switch (e.type) {
      case "arr":
        if (e.req.dead) return
        if (this.live) this.pending.shift()
        this.counters.requests++
        this.secArrivals++
        if (!this.admit(e.req)) return
        this.dispatch(e.req)
        break
      case "retry":
        if (!e.req.finished) this.dispatch(e.req)
        break
      case "recv":
        this.recv(e.req)
        break
      case "io":
        this.ioDone(e.req)
        break
      case "dbq":
        this.dbDone(e.req)
        break
      case "ps":
        this.psTick(e.pod, e.v)
        break
      case "resp":
        this.respond(e.req)
        break
      case "timeout":
        this.timeout(e.req)
        break
      case "hc":
        this.healthCheck()
        this.push(this.t + HC_EVERY, { type: "hc" })
        break
      case "ctrl":
        this.reconcile()
        this.push(this.t + CTRL_EVERY, { type: "ctrl" })
        break
      case "hpa":
        this.autoscale()
        this.push(this.t + HPA_EVERY, { type: "hpa" })
        break
      case "tick":
        this.tick()
        this.push(this.t + 1000, { type: "tick" })
        break
      case "tl":
        this.sample()
        this.push(this.t + TL_EVERY, { type: "tl" })
        break
      case "fn":
        e.fn(this)
        break
    }
  }
  private bucketSize() {
    return Math.max(5, this.res.rateLimit * 0.2)
  }
  /** token bucket at the balancer */
  private admit(req: Req) {
    const lim = this.res.rateLimit
    if (lim <= 0) return true
    this.tokens = Math.min(this.bucketSize(), this.tokens + ((this.t - this.lastRefill) * lim) / 1000)
    this.lastRefill = this.t
    if (this.tokens >= 1) {
      this.tokens -= 1
      return true
    }
    req.code = 429
    req.finished = true
    this.counters.limited++
    this.record(req)
    return false
  }
  private dispatch(req: Req) {
    let E = this.eligible()
    if (req.lastPod && E.length > 1) E = E.filter((p) => p !== req.lastPod)
    const pod = E.length ? (BALANCER_BY_ID[this.alg] ?? BALANCER_BY_ID.rr).pick(this, req, E) : null
    if (!pod) {
      req.code = 503
      req.finished = true
      this.record(req)
      this.hooks?.lbReject()
      return
    }
    this.counters.attempts++
    req.pod = pod
    pod.outstanding++
    this.hooks?.dispatch(req, pod)
    this.push(this.t + HOP, { type: "recv", req })
    if (!req.tq) {
      req.tq = true
      this.push(req.tArr + TIMEOUT, { type: "timeout", req })
    }
  }
  private eject(p: Pod, why: string) {
    if (!p.healthy) return
    p.healthy = false
    p.hcPass = 0
    this.topology(`${p.short} ${why}`)
  }
  private recv(req: Req) {
    if (req.finished || !req.pod) return
    const p = req.pod
    if (p.down) {
      // passive health check: connection refused, drop the pod and retry once
      this.eject(p, "left the pool")
      if (!req.connRetried) {
        req.connRetried = true
        p.outstanding--
        req.lastPod = p
        req.pod = null
        this.push(this.t + HOP, { type: "retry", req })
        return
      }
      req.code = 502
      this.push(this.t + HOP, { type: "resp", req })
      this.hooks?.error(p)
      return
    }
    req.epoch = p.epoch
    if (p.active.size < p.workers) this.begin(p, req)
    else if (p.queue.length < QMAX) {
      req.st = "q"
      req.enq = this.t
      p.queue.push(req)
    } else {
      req.code = 503
      this.push(this.t + HOP, { type: "resp", req })
      this.hooks?.error(p)
      const last = this.qfullLogged.get(p.uid) ?? -Infinity
      if (this.t - last > 10_000) {
        this.qfullLogged.set(p.uid, this.t)
        this.logEvent("warning", `Pod ${p.short} queue full (${QMAX}); returning 503`)
      }
    }
  }
  private begin(p: Pod, req: Req) {
    req.st = "a"
    p.active.add(req)
    if (!this.checkMem(p)) return false
    if (req.cacheHit) this.push(this.t + 1, { type: "io", req })
    else if (this.dbActive < this.dbCfg.pool) this.startQuery(req)
    else this.dbWaiting.push(req)
    return true
  }
  private startQuery(req: Req) {
    this.dbActive++
    req.qStart = this.t
    let start = this.t
    const mg = this.migration
    if (mg && req.locked && mg.m.lockMs > 0 && this.t < mg.start + mg.m.lockMs) start = mg.start + mg.m.lockMs
    this.push(start + this.wl.io * req.ioW * this.dbSlowFactor(), { type: "dbq", req })
  }
  private pumpDb() {
    while (this.dbActive < this.dbCfg.pool && this.dbWaiting.length) {
      const r = this.dbWaiting.shift()!
      if (!r.pod || r.epoch !== r.pod.epoch || r.pod.down) continue
      this.startQuery(r)
    }
  }
  private dbDone(req: Req) {
    this.dbActive--
    if (this.live) this.dbLat.push({ t: this.t, lat: this.t - req.qStart })
    this.pumpDb()
    this.ioDone(req)
  }
  private checkMem(p: Pod) {
    if (!p.down && this.memUsed(p) > p.memLimit) {
      this.crash(p, "oom")
      return false
    }
    return true
  }
  private pull(p: Pod) {
    while (!p.down && p.active.size < p.workers && p.queue.length) {
      const r = p.queue.shift()!
      r.st = null
      if (r.finished) continue
      if (this.res.shedMs > 0 && this.t - r.enq > this.res.shedMs) {
        r.code = 503
        this.counters.shed++
        this.push(this.t + HOP, { type: "resp", req: r })
        continue
      }
      if (!this.begin(p, r)) return
    }
  }
  /** processor sharing: advance the pod's virtual work clock to now */
  private advance(p: Pod) {
    const dt = this.t - p.vT
    const k = p.jobs.length
    const c = this.cap(p)
    if (k && dt > 0) {
      p.cpuInt += Math.min(c, k) * dt
      p.V += Math.min(1, c / k) * dt
    }
    p.vT = this.t
  }
  private resched(p: Pod) {
    this.advance(p)
    p.psVer++
    if (p.down || !p.jobs.length) return
    const r = Math.min(1, this.cap(p) / p.jobs.length)
    this.push(this.t + Math.max(0, p.jobs[0].fv - p.V) / r, { type: "ps", pod: p, v: p.psVer })
  }
  private ioDone(req: Req) {
    const p = req.pod
    if (!p || req.epoch !== p.epoch || p.down) return
    this.advance(p)
    req.fv = p.V + this.wl.cpu * req.cpuW * RELEASES[p.version.quality].cpuMult
    const J = p.jobs
    let lo = 0
    let hi = J.length
    while (lo < hi) {
      const m = (lo + hi) >> 1
      if (J[m].fv < req.fv) lo = m + 1
      else hi = m
    }
    J.splice(lo, 0, req)
    this.resched(p)
  }
  private psTick(p: Pod, v: number) {
    if (v !== p.psVer) return
    this.advance(p)
    const J = p.jobs
    const errRate = RELEASES[p.version.quality].errRate
    while (J.length && J[0].fv <= p.V + 1e-6) {
      const r = J.shift()!
      p.active.delete(r)
      r.st = null
      r.code = errRate > 0 && this.rngMisc() < errRate ? 500 : 200
      this.push(this.t + HOP, { type: "resp", req: r })
    }
    this.resched(p)
    this.pull(p)
  }
  private respond(req: Req) {
    if (req.finished) return
    const p = req.pod
    if (p) {
      p.outstanding--
      if (req.code >= 500) {
        p.consecErr++
        if (this.res.outlier && p.consecErr >= OUTLIER_CONSEC && p.ejectedUntil <= this.t && this.inPool(p)) {
          p.ejectedUntil = this.t + OUTLIER_EJECT
          p.consecErr = 0
          this.counters.ejections++
          this.logEvent("warning", `Outlier detection ejected ${p.short} for ${OUTLIER_EJECT / 1000} s after ${OUTLIER_CONSEC} errors in a row`)
        }
      } else p.consecErr = 0
    }
    const retryable = req.code === 500 || req.code === 502 || req.code === 503
    if (retryable && req.attempt < this.res.retries) {
      const backoff = 25 * Math.pow(2, req.attempt) * (0.5 + this.rngMisc())
      if (this.t + backoff < req.tArr + TIMEOUT) {
        req.attempt++
        req.lastPod = p
        req.pod = null
        this.counters.retries++
        this.push(this.t + backoff, { type: "retry", req })
        return
      }
    }
    req.finished = true
    this.record(req)
  }
  private timeout(req: Req) {
    if (req.finished) return
    req.finished = true
    req.code = 504
    const p = req.pod
    if (p) {
      p.outstanding--
      if (req.st === "q") {
        const i = p.queue.indexOf(req)
        if (i >= 0) p.queue.splice(i, 1)
        req.st = null
      }
    }
    this.record(req)
  }
  private record(req: Req) {
    const lat = this.t - req.tArr
    const ok = req.code === 200
    const p = req.pod
    if (this.live) this.resp.push({ t: this.t, lat, code: req.code, slot: p ? p.slot : -1, uid: p ? p.uid : -1, ver: p ? p.version.revision : -1 })
    if (this.all && this.t >= this.warm) {
      this.all.n++
      if (ok) this.all.lat.push(lat)
      else this.all.err++
    }
  }
  private dropAll(p: Pod) {
    for (const r of [...p.active, ...p.queue]) {
      if (!r.finished) {
        r.code = 502
        this.push(this.t + HOP, { type: "resp", req: r })
      }
      r.st = null
    }
    p.active.clear()
    p.queue = []
    p.jobs = []
    p.psVer++
  }
  crash(p: Pod, reason: Exclude<DownReason, "boot" | "pending" | null>) {
    if (p.down) return
    this.advance(p)
    p.down = true
    p.reason = reason
    p.epoch++
    p.restarts++
    p.leak = 0
    if (this.t >= this.warm) {
      this.restarts++
      if (reason === "oom") this.ooms++
    }
    // open connections get reset; the balancer sees that and stops routing here
    const was = this.inPool(p)
    p.healthy = false
    p.hcPass = 0
    if (was) this.topology(`${p.short} ${reason === "oom" ? "OOMKilled" : "crashed"}`)
    this.dropAll(p)
    if (reason === "oom") this.logEvent("error", `Pod ${p.short} OOMKilled at ${Math.round(p.memLimit)} MiB; restarting`)
    else if (reason === "crash") this.logEvent("error", `Pod ${p.short} crashed; restarting`)
    const ep = p.epoch
    if (reason !== "node") {
      this.push(this.t + RESTART, {
        type: "fn",
        fn: (S) => {
          if (p.epoch === ep && p.down && !p.removed && p.node?.ready) {
            p.down = false
            p.reason = null
            p.vT = S.t
            p.hcPass = 0
          }
        },
      })
    }
    this.hooks?.crash(p)
  }

  /* ================= internals: control loops ================= */
  private healthCheck() {
    let label: string | null = null
    for (const p of this.pods) {
      if (p.removed) continue
      if (p.down) {
        p.hcPass = 0
        if (p.healthy) {
          p.healthy = false
          label = `${p.short} left the pool`
        }
      } else {
        p.hcPass++
        if (!p.healthy && p.hcPass >= HC_RISE) {
          p.healthy = true
          if (!p.standby) label = `${p.short} joined the pool`
        }
      }
    }
    if (label) this.topology(label)
  }
  private ready(p: Pod) {
    return !p.removed && !p.down && p.healthy
  }
  private scaleTo(v: Version, want: number, pods: Pod[]) {
    const mine = pods.filter((p) => p.version === v && !p.removed)
    for (let i = mine.length; i < want && this.pods.length < MAXPODS + 4; i++) this.createPod(v)
    if (mine.length > want) {
      const order = [...mine].sort((a, b) => this.victimScore(a) - this.victimScore(b))
      for (const p of order.slice(0, mine.length - want)) this.terminate(p)
    }
  }
  /** lower = removed first: pending, then starting, then newest */
  private victimScore(p: Pod) {
    if (p.node === null) return 0
    if (!this.ready(p)) return 1
    return 2 + 1 / (1 + p.createdAt)
  }
  private reconcile() {
    for (const p of this.pods) if (p.node === null && !p.removed) this.schedule(p)
    const want = this.desired()
    const r = this.rollout
    const live = this.livePods()
    if (!r || this.isDone(r)) {
      for (const p of live) if (p.version !== this.current) this.terminate(p)
      this.scaleTo(this.current, want, live)
    } else if (r.state !== "paused") this.stepRollout(r, want, live)
    this.clusterAutoscale()
  }
  private versionFails(r: Rollout) {
    const stats = this.versionStats(8000)
    const nw = stats.get(r.to.revision)
    const od = stats.get(r.from.revision)
    const newOoms = this.pods.filter((p) => p.version === r.to && p.restarts > 0).length
    if (newOoms >= 2) return "new pods keep restarting"
    if (!nw || nw.n < 40) return null
    const baseErr = od?.err ?? 0
    if (nw.err > Math.max(0.02, baseErr * 3)) return `error rate ${(nw.err * 100).toFixed(1)}% vs ${(baseErr * 100).toFixed(1)}%`
    if (od && od.n >= 40 && Number.isFinite(od.p99) && nw.p99 > od.p99 * 1.6 + 20) return `p99 ${Math.round(nw.p99)} ms vs ${Math.round(od.p99)} ms`
    return null
  }
  private complete(r: Rollout) {
    r.state = "complete"
    r.endedAt = this.t
    r.progress = 1
    r.step = "Complete"
    this.current = r.to
    this.logEvent("success", `Rollout #${r.to.revision} complete: ${r.to.id} on all pods`)
  }
  private stepRollout(r: Rollout, want: number, live: Pod[]) {
    const old = live.filter((p) => p.version === r.from)
    const neu = live.filter((p) => p.version === r.to)
    const readyNew = neu.filter((p) => this.ready(p))
    const readyOld = old.filter((p) => this.ready(p))
    for (const p of live) if (p.version !== r.from && p.version !== r.to) this.terminate(p)

    if (r.autoRollback && (r.state === "analyzing" || r.canaryDone || r.switched || r.strategy === "rolling")) {
      const why = this.versionFails(r)
      if (why) {
        this.rollback(`automatic, ${why}`)
        return
      }
    }

    const rolling = () => {
      if (neu.length < want && old.length + neu.length < want + 1) this.createPod(r.to)
      if (old.length > 0 && readyOld.length + readyNew.length > want) {
        const victim = [...old].sort((a, b) => this.victimScore(a) - this.victimScore(b))[0]
        this.terminate(victim)
      }
      r.progress = Math.min(1, readyNew.length / Math.max(1, want))
      r.step = `Updated ${readyNew.length} of ${want} pods`
      if (old.length === 0 && readyNew.length >= want) this.complete(r)
    }

    if (r.strategy === "rolling") {
      rolling()
      return
    }

    if (r.strategy === "canary") {
      if (!r.canaryDone) {
        this.scaleTo(r.from, want, live)
        if (neu.length === 0) {
          this.createPod(r.to, true)
          r.step = "Starting canary pod"
          return
        }
        if (readyNew.length === 0) {
          r.step = "Waiting for canary to be ready"
          return
        }
        if (r.analysisUntil === 0) {
          r.analysisUntil = this.t + ANALYSIS
          r.state = "analyzing"
          this.logEvent("info", `Canary ${readyNew[0].short} is taking ~${Math.round(100 / (want + 1))}% of traffic; analysing for ${ANALYSIS / 1000} s`)
        }
        const left = Math.max(0, r.analysisUntil - this.t)
        r.step = `Canary analysis, ${Math.ceil(left / 1000)} s left`
        r.progress = 0.1 + 0.2 * (1 - left / ANALYSIS)
        if (this.t >= r.analysisUntil) {
          r.canaryDone = true
          r.state = "progressing"
          for (const p of neu) p.canary = false
          this.logEvent("success", `Canary passed; promoting ${r.to.id}`)
        }
        return
      }
      rolling()
      return
    }

    // blue/green
    if (!r.switched) {
      this.scaleTo(r.from, want, live)
      for (const p of neu) p.standby = true
      if (neu.length < want) for (let i = neu.length; i < want; i++) this.createPod(r.to).standby = true
      r.step = `Green ${readyNew.length} of ${want} ready`
      r.progress = 0.5 * (readyNew.length / Math.max(1, want))
      if (readyNew.length >= want) {
        for (const p of neu) p.standby = false
        for (const p of old) p.standby = true
        r.switched = true
        r.analysisUntil = this.t + ANALYSIS
        r.state = "analyzing"
        this.topology("switched to green")
        this.logEvent("info", `Switched traffic to green (${r.to.id}); keeping blue for ${ANALYSIS / 1000} s`)
        this.mark("switch")
      }
      return
    }
    const left = Math.max(0, r.analysisUntil - this.t)
    if (left > 0) {
      r.step = `Green serving, blue kept ${Math.ceil(left / 1000)} s`
      r.progress = 0.5 + 0.4 * (1 - left / ANALYSIS)
      return
    }
    for (const p of old) this.terminate(p)
    r.state = "progressing"
    if (old.length === 0) this.complete(r)
    else r.step = "Draining blue"
  }
  private autoscale() {
    if (!this.hpa.enabled) return
    const running = this.pods.filter((p) => this.inPool(p) && !p.down)
    const cur = this.hpaDesired
    if (!running.length) return
    const util = running.reduce((s, p) => s + this.cpu(p, 12), 0) / running.length
    const ratio = util / this.hpa.target
    const reactive = Math.abs(ratio - 1) <= 0.1 ? cur : Math.ceil(cur * ratio)
    let predictive = 0
    if (this.hpa.predictive && this.forecast.length) {
      let peak = 0
      for (const f of this.forecast) if (f.t <= this.t + HPA_LEAD) peak = Math.max(peak, f.v)
      predictive = Math.ceil(peak / (this.perPod() * this.hpa.target))
    }
    const rec = clamp(Math.max(reactive, predictive), this.hpa.min, this.hpa.max)
    this.hpaInfo = { util, reactive, predictive }
    this.hpaRecs.push({ t: this.t, n: rec })
    while (this.hpaRecs.length && this.hpaRecs[0].t < this.t - HPA_STABILIZE) this.hpaRecs.shift()
    let next = cur
    if (rec > cur) next = Math.min(rec, Math.max(cur * 2, cur + 4))
    else {
      const stable = Math.max(...this.hpaRecs.map((x) => x.n))
      if (stable < cur) next = stable
    }
    if (next !== cur) {
      this.hpaDesired = next
      const why = predictive > reactive && next > cur ? `forecast ${Math.round(predictive * this.perPod() * this.hpa.target)} req/s` : `CPU ${Math.round(util * 100)}% vs target ${Math.round(this.hpa.target * 100)}%`
      this.logEvent("info", `HPA scaled api from ${cur} to ${next} replicas (${why})`)
      this.mark(`${cur}→${next}`)
    }
  }
  private clusterAutoscale() {
    if (!this.autoscaler) return
    const pendingPods = this.pods.filter((p) => p.node === null && !p.removed && this.t - p.createdAt > 1500)
    const provisioning = this.nodes.filter((n) => n.provisioning).length
    if (pendingPods.length && !provisioning && this.nodes.filter((n) => !this.downZones.has(n.zone)).length < MAXNODES) this.addNode()
    const alive = this.nodes.filter((n) => n.ready)
    for (const n of alive) {
      const used = this.pods.some((p) => p.node === n)
      if (used) n.emptySince = Infinity
      else if (n.emptySince === Infinity) n.emptySince = this.t
      if (!used && this.t - n.emptySince > NODE_IDLE && alive.length > 3 && !pendingPods.length) {
        this.nodes.splice(this.nodes.indexOf(n), 1)
        this.logEvent("info", `Cluster autoscaler removed empty node ${n.name}`)
        break
      }
    }
    // nodes lost for good in a down zone stay listed as NotReady
  }
  private tick() {
    this.rateHist.push(this.secArrivals)
    this.secArrivals = 0
    if (this.rateHist.length > RATE_KEEP) this.rateHist.shift()
    for (const p of this.pods) {
      const leak = RELEASES[p.version.quality].leak
      if (leak > 0 && !p.down) {
        p.leak += leak
        this.checkMem(p)
      }
    }
    if (!this.live && !this.hpa.predictive) return
    const ready = this.pods.filter((p) => this.inPool(p) && !p.down).length
    this.rates.push({ t: this.t, rps: this.rateHist[this.rateHist.length - 1], ready, desired: this.desired(), capacity: this.capacity() })
    if (this.rates.length > RATE_KEEP) this.rates.shift()
    this.forecast = forecast(this.rateHist, this.t, PATTERNS[this.pattern].period, FORECAST_H)
  }
  private sample() {
    for (const p of [...this.pods]) {
      this.advance(p)
      const u = (p.cpuInt - p.prevCpu) / (TL_EVERY * Math.max(0.01, this.cap(p)))
      p.prevCpu = p.cpuInt
      p.cpuUtil.push(clamp(u, 0, 1))
      if (p.cpuUtil.length > WIN / TL_EVERY) p.cpuUtil.shift()
      if (p.removed && p.active.size + p.queue.length === 0 && p.outstanding === 0) this.purge(p)
    }
    if (!this.live) return
    const from = this.t - TL_WIN
    const lats: number[] = []
    let err = 0
    let tot = 0
    for (let i = this.resp.length - 1; i >= 0; i--) {
      const r = this.resp[i]
      if (r.t < from) break
      tot++
      if (r.code === 200) lats.push(r.lat)
      else err++
    }
    lats.sort(byNum)
    this.timeline.push({ t: this.t, p99: quantile(lats, 0.99), err: tot ? err / tot : 0, thr: lats.length / (TL_WIN / 1000) })
    const cut = this.t - TL_SPAN - 1000
    while (this.timeline.length && this.timeline[0].t < cut) this.timeline.shift()
    while (this.markers.length && this.markers[0].t < this.t - RATE_KEEP * 1000) this.markers.shift()
    const keep = this.t - 9000
    let i = 0
    while (i < this.resp.length && this.resp[i].t < keep) i++
    if (i) this.resp.splice(0, i)
    i = 0
    while (i < this.dbLat.length && this.dbLat[i].t < this.t - WIN) i++
    if (i) this.dbLat.splice(0, i)
  }
}
