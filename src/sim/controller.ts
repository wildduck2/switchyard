import { useEffect, useRef, useSyncExternalStore } from "react"

import { BALANCER_BY_ID } from "./algorithms"
import { MIGRATIONS } from "./catalog"
import { PREWARM, WIN } from "./constants"
import { Sim } from "./engine"
import { defaultConfig, SCENARIO_BY_ID } from "./scenarios"
import type {
  DbConfig,
  HpaConfig,
  InstanceTypeId,
  LogEvent,
  PatternId,
  Pod,
  PodState,
  PodTemplate,
  ReleaseQuality,
  Req,
  ResilienceConfig,
  RolloutState,
  SimConfig,
  SimHooks,
  Strategy,
  TopologyMove,
  WorkloadId,
} from "./types"
import { byNum, h32, quantile } from "./util"
import type { RaceResult, WorkerRequest, WorkerResponse } from "./worker"
import { WORKLOADS } from "./workloads"

/** A pod as the map draws it, recorded every frame so the map can replay it with a delay. */
export interface PodRecord {
  t: number
  active: number
  queue: number
  mem: number
  cpu: number
  state: PodState
  inPool: boolean
}

export interface Dot {
  uid: number
  slot: number
  t0: number
  /** -1..1, sideways position inside the tunnel */
  lane: number
}

export interface VisEvent {
  uid: number
  t: number
  kind: "error" | "crash"
  shownAt?: number
}

export interface PodRow {
  uid: number
  slot: number
  name: string
  short: string
  version: string
  revision: number
  canary: boolean
  node: string | null
  zone: string | null
  state: PodState
  vcpu: number
  memLimit: number
  workers: number
  active: number
  queue: number
  cpu: number
  mem: number
  restarts: number
  down: boolean
  removed: boolean
}

export interface NodeRow {
  id: number
  name: string
  zone: string
  type: InstanceTypeId
  price: number
  cpu: number
  mem: number
  cpuReq: number
  memReq: number
  /** actual CPU used by its pods, vCPU */
  cpuUsed: number
  speed: number
  ready: boolean
  provisioning: boolean
  pods: { uid: number; slot: number; short: string; state: PodState }[]
}

export interface RolloutRow {
  id: number
  revision: number
  from: string
  to: string
  quality: ReleaseQuality
  strategy: Strategy
  state: RolloutState
  step: string
  progress: number
  startedAt: number
  endedAt: number | null
  reason: string | null
}

export interface PlanRow {
  pods: number
  p99: number
  err: number
  cpu: number
  nodes: number
  cost: number
  meets: boolean
}

export interface Snapshot {
  t: number
  running: boolean
  speed: number
  scenario: string
  alg: string
  wl: WorkloadId
  rps: number
  pattern: PatternId
  skew: number
  capacity: number
  topClientShare: number
  thr: number
  p99: number
  p50: number
  err: number
  codes: Record<string, number>
  ready: number
  desired: number
  total: number
  restarts: number
  ooms: number
  costPerHour: number
  pods: PodRow[]
  nodes: NodeRow[]
  downZones: string[]
  autoscaler: boolean
  nodeType: InstanceTypeId
  replicas: number
  hpa: HpaConfig
  hpaInfo: { util: number; reactive: number; predictive: number }
  resilience: ResilienceConfig
  retriesPerSec: number
  amplification: number
  ejected: number
  db: DbConfig & { active: number; waiting: number; p99: number; slow: boolean }
  migration: { id: string; name: string; progress: number; locked: boolean } | null
  migrationsRun: string[]
  current: { id: string; revision: number; quality: ReleaseQuality; template: PodTemplate }
  rollout: RolloutRow | null
  history: RolloutRow[]
  versionStats: { revision: number; p99: number; err: number; n: number }[]
  forecastNext: number | null
  events: LogEvent[]
  lastMove: TopologyMove | null
  race: RaceResult[] | null
  plan: { rows: PlanRow[]; best: number | null; busy: boolean; rps: number; sloMs: number }
}

type FrameCallback = (now: number, dt: number) => void

function rolloutRow(r: NonNullable<Sim["rollout"]>): RolloutRow {
  return {
    id: r.id,
    revision: r.to.revision,
    from: r.from.id,
    to: r.to.id,
    quality: r.to.quality,
    strategy: r.strategy,
    state: r.state,
    step: r.step,
    progress: r.progress,
    startedAt: r.startedAt,
    endedAt: r.endedAt,
    reason: r.reason,
  }
}

/**
 * Owns the running simulation, the animation loop and the visual state the
 * canvases draw from. React reads a throttled snapshot through
 * useSyncExternalStore; canvases subscribe to every frame with useFrame.
 */
export class SimController {
  sim!: Sim
  speed = 0.25
  running = true
  alg = "rr"
  scenario = "noisy"
  race: RaceResult[] | null = null
  plan: Snapshot["plan"] = { rows: [], best: null, busy: false, rps: 600, sloMs: 150 }

  dotsIn: Req[] = []
  dotsOut: Dot[] = []
  events: VisEvent[] = []
  pulses: number[] = []
  history = new Map<number, PodRecord[]>()
  flow = 0

  private visOn = false
  private lastErr = new Map<number, number>()
  private lastPulse = 0
  private listeners = new Set<() => void>()
  private frameCbs = new Set<FrameCallback>()
  private snap: Snapshot
  private raf = 0
  private lastFrame = 0
  private lastSnap = 0
  private raceTimer: ReturnType<typeof setTimeout> | undefined
  private worker: Worker | null = null
  private reqId = 0
  private raceReq = 0
  private planReq = 0
  private retryRate = 0
  private lastCounters = { t: 0, retries: 0 }

  private hooks: SimHooks = {
    incoming: (req) => {
      if (this.visOn) this.dotsIn.push(req)
    },
    dispatch: (req, pod) => {
      if (!this.visOn) return
      this.dotsOut.push({ uid: pod.uid, slot: pod.slot, t0: this.sim.t, lane: ((h32(`r${req.id}`) % 1000) / 1000) * 2 - 1 })
      const now = performance.now()
      if (now - this.lastPulse > 160) {
        this.lastPulse = now
        this.pulses.push(now)
      }
    },
    error: (pod) => {
      const last = this.lastErr.get(pod.uid) ?? -1e9
      if (this.sim.t - last < 60) return
      this.lastErr.set(pod.uid, this.sim.t)
      this.events.push({ uid: pod.uid, t: this.sim.t, kind: "error" })
    },
    crash: (pod) => {
      this.events.push({ uid: pod.uid, t: this.sim.t, kind: "crash" })
    },
    lbReject: () => {
      this.events.push({ uid: -1, t: this.sim.t, kind: "error" })
    },
  }

  constructor() {
    this.applyScenario("noisy", false)
    this.snap = this.computeSnapshot()
  }

  /* ---------- timing ---------- */
  /** real ms a request takes to cross a tunnel on screen */
  get travelMs() {
    return this.speed <= 0.25 ? 1100 : this.speed <= 1 ? 750 : 520
  }
  /** the same, in sim ms: the map shows pods this far in the past so requests arrive as the pod receives them */
  get delay() {
    return this.travelMs * this.speed
  }
  podView(p: Pod): PodRecord {
    const h = this.history.get(p.uid)
    if (!h || !h.length) return this.record(p)
    const target = this.sim.t - this.delay
    for (let i = h.length - 1; i >= 0; i--) if (h[i].t <= target) return h[i]
    return h[0]
  }

  /* ---------- React plumbing ---------- */
  subscribe = (l: () => void) => {
    this.listeners.add(l)
    return () => this.listeners.delete(l)
  }
  getSnapshot = () => this.snap
  onFrame(cb: FrameCallback) {
    this.frameCbs.add(cb)
    return () => {
      this.frameCbs.delete(cb)
    }
  }
  startLoop() {
    if (this.raf) return
    this.lastFrame = performance.now()
    const tick = (now: number) => {
      const dt = Math.min(64, now - this.lastFrame)
      this.lastFrame = now
      if (this.running) {
        this.sim.lookahead = this.delay
        this.sim.step(this.sim.t + dt * this.speed)
        this.flow += dt * Math.min(2, 0.4 + this.speed * 2)
        this.recordHistory()
      }
      for (const cb of this.frameCbs) cb(now, dt)
      if (now - this.lastSnap > 250) {
        this.lastSnap = now
        this.emit()
      }
      this.raf = requestAnimationFrame(tick)
    }
    this.raf = requestAnimationFrame(tick)
  }
  stopLoop() {
    cancelAnimationFrame(this.raf)
    this.raf = 0
  }
  /** short histories for the small charts, sampled at every snapshot */
  series = { dbActive: [] as number[], dbP99: [] as number[], retries: [] as number[] }
  private emit() {
    this.snap = this.computeSnapshot()
    const push = (a: number[], v: number) => {
      a.push(Number.isFinite(v) ? v : 0)
      if (a.length > 80) a.shift()
    }
    if (this.running) {
      push(this.series.dbActive, this.snap.db.active)
      push(this.series.dbP99, this.snap.db.p99)
      push(this.series.retries, this.snap.retriesPerSec)
    }
    for (const l of this.listeners) l()
  }

  /* ---------- worker ---------- */
  private getWorker() {
    if (this.worker || typeof Worker === "undefined") return this.worker
    this.worker = new Worker(new URL("./worker.ts", import.meta.url), { type: "module" })
    this.worker.onmessage = (e: MessageEvent<WorkerResponse>) => {
      const m = e.data
      if (m.kind === "race" && m.id === this.raceReq) {
        this.race = m.rows
        this.emit()
      } else if (m.kind === "plan-row" && m.id === this.planReq) {
        this.plan = { ...this.plan, rows: [...this.plan.rows, m.row] }
        this.emit()
      } else if (m.kind === "plan-done" && m.id === this.planReq) {
        this.plan = { ...this.plan, best: m.best, busy: false }
        this.emit()
      }
    }
    return this.worker
  }
  private post(msg: WorkerRequest) {
    this.getWorker()?.postMessage(msg)
  }

  /* ---------- actions ---------- */
  setRunning(v: boolean) {
    this.running = v
    this.emit()
  }
  toggle() {
    this.setRunning(!this.running)
  }
  setSpeed(v: number) {
    this.speed = v
    this.emit()
  }
  setAlg(id: string) {
    this.alg = id
    this.sim.setAlg(id)
    this.emit()
  }
  setWorkload(id: WorkloadId) {
    const cfg = this.currentConfig()
    const wl = WORKLOADS[id]
    cfg.wl = id
    cfg.template = { ...cfg.template, workers: wl.workers }
    const perPod = (cfg.template.vcpu * 1000) / wl.cpu
    cfg.rps = Math.min(wl.max, Math.max(1, Math.round(perPod * cfg.replicas * 0.65)))
    this.start(cfg, [])
    this.sim.logEvent("info", `Switched workload to ${wl.name}`)
  }
  setRate(r: number) {
    this.sim.setRate(r)
    this.dotsIn = []
    this.changed()
  }
  setPattern(p: PatternId) {
    this.sim.setPattern(p)
    this.dotsIn = []
    this.changed()
  }
  setSkew(s: number) {
    this.sim.setSkew(s)
    this.changed()
  }
  setReplicas(n: number) {
    this.sim.setReplicas(n)
    this.changed()
  }
  setHpa(h: Partial<HpaConfig>) {
    this.sim.setHpa(h)
    this.changed()
  }
  setResilience(r: Partial<ResilienceConfig>) {
    this.sim.setResilience(r)
    this.changed()
  }
  setDb(d: Partial<DbConfig>) {
    this.sim.setDb(d)
    this.changed()
  }
  slowDb() {
    this.sim.slowDb()
    this.emit()
  }
  runMigration(id: string) {
    const m = MIGRATIONS.find((x) => x.id === id)
    if (m) this.sim.runMigration(m)
    this.emit()
  }
  deploy(opts: { quality?: ReleaseQuality; template?: PodTemplate; strategy: Strategy; autoRollback: boolean }) {
    this.sim.deploy(opts)
    this.emit()
  }
  pauseRollout(p: boolean) {
    this.sim.pauseRollout(p)
    this.emit()
  }
  rollback() {
    this.sim.rollback()
    this.emit()
  }
  killPod(uid: number) {
    const p = this.sim.pods.find((x) => x.uid === uid)
    if (p) this.sim.killPod(p)
    this.emit()
  }
  failNode(id: number) {
    const n = this.sim.nodes.find((x) => x.id === id)
    if (n) this.sim.failNode(n)
    this.emit()
  }
  recoverNode(id: number) {
    const n = this.sim.nodes.find((x) => x.id === id)
    if (n) this.sim.recoverNode(n)
    this.emit()
  }
  toggleNoisy(id: number) {
    const n = this.sim.nodes.find((x) => x.id === id)
    if (n) this.sim.setNodeSpeed(n, n.speed < 1 ? 1 : 0.5)
    this.changed()
  }
  failZone(z: string) {
    this.sim.failZone(z)
    this.emit()
  }
  recoverZone(z: string) {
    this.sim.recoverZone(z)
    this.emit()
  }
  addNode(zone?: string) {
    this.sim.addNode(zone)
    this.emit()
  }
  setClusterAutoscaler(on: boolean) {
    this.sim.setClusterAutoscaler(on)
    this.emit()
  }
  setNodeType(t: InstanceTypeId) {
    this.sim.setNodeType(t)
    this.emit()
  }
  restart() {
    this.start(this.currentConfig(), SCENARIO_BY_ID[this.scenario]?.script ?? [])
  }
  applyScenario(id: string, emit = true) {
    const s = SCENARIO_BY_ID[id]
    if (!s) return
    this.scenario = id
    const cfg = defaultConfig()
    cfg.alg = this.alg
    s.config?.(cfg)
    this.start(cfg, s.script ?? [], emit)
  }
  planCapacity(rps: number, sloMs: number) {
    this.planReq = ++this.reqId
    this.plan = { rows: [], best: null, busy: true, rps, sloMs }
    this.post({ id: this.planReq, kind: "plan", cfg: this.currentConfig(), rps, sloMs })
    this.emit()
  }
  currentConfig(): SimConfig {
    const s = this.sim
    return {
      alg: this.alg,
      wl: s.workloadId,
      rps: s.rps,
      pattern: s.pattern,
      skew: s.skew,
      replicas: s.hpa.enabled ? s.hpaDesired : s.replicas,
      template: { ...s.current.template },
      hpa: { ...s.hpa },
      resilience: { ...s.res },
      db: { ...s.dbCfg },
      cluster: {
        nodes: s.nodes.filter((n) => n.ready || n.provisioning).map((n) => ({ zone: n.zone, type: n.type.id, speed: n.speed })),
        autoscaler: s.autoscaler,
        nodeType: s.nodeType,
      },
    }
  }

  /* ---------- internals ---------- */
  private changed() {
    this.emit()
    this.raceSoon()
  }
  private raceSoon(ms = 400) {
    clearTimeout(this.raceTimer)
    this.raceTimer = setTimeout(() => {
      this.raceReq = ++this.reqId
      this.post({ id: this.raceReq, kind: "race", cfg: this.currentConfig() })
    }, ms)
  }
  private start(cfg: SimConfig, script: [number, (sim: Sim) => void][], emit = true) {
    this.visOn = false
    this.dotsIn = []
    this.dotsOut = []
    this.events = []
    this.pulses = []
    this.history.clear()
    this.lastErr.clear()
    this.race = null
    this.sim = new Sim(cfg, (Math.random() * 4294967296) >>> 0, this.hooks)
    for (const [t, fn] of script) this.sim.at(PREWARM + t, fn)
    this.sim.step(PREWARM)
    this.sim.restarts = 0
    this.sim.ooms = 0
    for (const p of this.sim.pods) p.restarts = 0
    this.sim.log = []
    this.sim.logEvent("info", `Scenario started: ${SCENARIO_BY_ID[this.scenario]?.label ?? "custom"}`)
    this.lastCounters = { t: this.sim.t, retries: this.sim.counters.retries }
    this.retryRate = 0
    this.events = []
    this.visOn = true
    this.recordHistory()
    if (emit) this.emit()
    this.raceSoon(60)
  }
  private record(p: Pod): PodRecord {
    return {
      t: this.sim.t,
      active: p.active.size,
      queue: p.queue.length,
      mem: this.sim.memUsed(p),
      cpu: this.sim.cpu(p, 3),
      state: this.sim.podState(p),
      inPool: this.sim.inPool(p),
    }
  }
  private recordHistory() {
    const keepFrom = this.sim.t - this.delay - 1000
    const alive = new Set<number>()
    for (const p of this.sim.pods) {
      alive.add(p.uid)
      let h = this.history.get(p.uid)
      if (!h) this.history.set(p.uid, (h = []))
      h.push(this.record(p))
      let i = 0
      while (i < h.length - 1 && h[i + 1].t < keepFrom) i++
      if (i) h.splice(0, i)
    }
    if (this.history.size > alive.size + 8) for (const k of this.history.keys()) if (!alive.has(k)) this.history.delete(k)
  }
  private computeSnapshot(): Snapshot {
    const s = this.sim
    const from = s.t - WIN
    const lats: number[] = []
    let err = 0
    let tot = 0
    const codes: Record<string, number> = {}
    for (let i = s.resp.length - 1; i >= 0; i--) {
      const r = s.resp[i]
      if (r.t < from) break
      tot++
      codes[r.code] = (codes[r.code] ?? 0) + 1
      if (r.code === 200) lats.push(r.lat)
      else err++
    }
    lats.sort(byNum)
    const dt = s.t - this.lastCounters.t
    if (dt >= 200) {
      const rate = ((s.counters.retries - this.lastCounters.retries) * 1000) / dt
      this.retryRate = this.retryRate * 0.6 + rate * 0.4
      this.lastCounters = { t: s.t, retries: s.counters.retries }
    }
    const pods: PodRow[] = [...s.pods]
      .sort((a, b) => a.uid - b.uid)
      .map((p) => ({
        uid: p.uid,
        slot: p.slot,
        name: p.name,
        short: p.short,
        version: p.version.id,
        revision: p.version.revision,
        canary: p.canary,
        node: p.node?.name ?? null,
        zone: p.node?.zone ?? null,
        state: s.podState(p),
        vcpu: p.vcpu,
        memLimit: p.memLimit,
        workers: p.workers,
        active: p.active.size,
        queue: p.queue.length,
        cpu: s.cpu(p),
        mem: s.memUsed(p),
        restarts: p.restarts,
        down: p.down,
        removed: p.removed,
      }))
    const nodes: NodeRow[] = s.nodes.map((n) => {
      const on = s.pods.filter((p) => p.node === n)
      const use = s.nodeUsage(n)
      return {
        id: n.id,
        name: n.name,
        zone: n.zone,
        type: n.type.id,
        price: n.type.price,
        cpu: n.cpu,
        mem: n.mem,
        cpuReq: use.cpu,
        memReq: use.mem,
        cpuUsed: on.reduce((a, p) => a + s.cpu(p) * s.cap(p), 0),
        speed: n.speed,
        ready: n.ready,
        provisioning: n.provisioning,
        pods: on.sort((a, b) => a.uid - b.uid).map((p) => ({ uid: p.uid, slot: p.slot, short: p.short, state: s.podState(p) })),
      }
    })
    const live = pods.filter((p) => !p.removed)
    const dbl = s.dbLat.map((x) => x.lat).sort(byNum)
    const mg = s.migration
    const vs = s.versionStats(8000)
    const nextF = s.forecast.find((f) => f.t >= s.t + 10000)
    return {
      t: s.t,
      running: this.running,
      speed: this.speed,
      scenario: this.scenario,
      alg: this.alg,
      wl: s.workloadId,
      rps: s.rps,
      pattern: s.pattern,
      skew: s.skew,
      capacity: s.capacity(),
      topClientShare: s.zipf[0],
      thr: lats.length / (WIN / 1000),
      p99: quantile(lats, 0.99),
      p50: quantile(lats, 0.5),
      err: tot ? err / tot : 0,
      codes,
      ready: live.filter((p) => p.state === "running").length,
      desired: s.desired(),
      total: live.length,
      restarts: s.restarts,
      ooms: s.ooms,
      costPerHour: s.costPerHour(),
      pods,
      nodes,
      downZones: [...s.downZones],
      autoscaler: s.autoscaler,
      nodeType: s.nodeType,
      replicas: s.replicas,
      hpa: { ...s.hpa },
      hpaInfo: { ...s.hpaInfo },
      resilience: { ...s.res },
      retriesPerSec: this.retryRate,
      amplification: s.counters.requests ? s.counters.attempts / Math.max(1, s.counters.requests - s.counters.limited) : 1,
      ejected: s.pods.filter((p) => p.ejectedUntil > s.t).length,
      db: { ...s.dbCfg, active: s.dbActive, waiting: s.dbWaiting.length, p99: quantile(dbl, 0.99), slow: s.t < s.dbSlowUntil },
      migration: mg
        ? { id: mg.m.id, name: mg.m.name, progress: Math.min(1, (s.t - mg.start) / mg.m.duration), locked: mg.m.lockMs > 0 && s.t < mg.start + mg.m.lockMs }
        : null,
      migrationsRun: [...s.migrationsRun],
      current: { id: s.current.id, revision: s.current.revision, quality: s.current.quality, template: { ...s.current.template } },
      rollout: s.rollout ? rolloutRow(s.rollout) : null,
      history: s.history.map(rolloutRow),
      versionStats: [...vs.entries()].map(([revision, v]) => ({ revision, ...v })),
      forecastNext: nextF ? nextF.v : null,
      events: s.log.slice(-80),
      lastMove: s.lastMove,
      race: this.race,
      plan: this.plan,
    }
  }
}

export const controller = new SimController()

export function useSimSnapshot() {
  return useSyncExternalStore(controller.subscribe, controller.getSnapshot)
}

/** run `cb` on every animation frame */
export function useFrame(cb: FrameCallback) {
  const ref = useRef(cb)
  ref.current = cb
  useEffect(() => controller.onFrame((now, dt) => ref.current(now, dt)), [])
}

export const balancerName = (id: string) => BALANCER_BY_ID[id]?.name ?? id
