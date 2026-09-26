import { useEffect, useRef, useSyncExternalStore } from "react"

import { MAXPODS, PREWARM, WIN } from "./constants"
import { Sim } from "./engine"
import { runRace, type RaceRow } from "./race"
import { SCENARIO_BY_ID } from "./scenarios"
import type { Pod, PodState, Req, ScenarioId, SimConfig, SimHooks, TopologyMove, WorkloadId } from "./types"
import { byNum, h32, quantile } from "./util"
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
  slot: number
  t0: number
  /** -1..1, sideways position inside the tunnel */
  lane: number
}

export interface VisEvent {
  slot: number
  t: number
  kind: "error" | "crash"
  shownAt?: number
}

export interface PodRow {
  slot: number
  name: string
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

export interface Snapshot {
  running: boolean
  speed: number
  alg: string
  scenario: ScenarioId
  wl: WorkloadId
  rps: number
  skew: number
  capacity: number
  topClientShare: number
  thr: number
  p99: number
  err: number
  ready: number
  total: number
  restarts: number
  ooms: number
  pods: PodRow[]
  canScaleUp: boolean
  canScaleDown: boolean
  lastMove: TopologyMove | null
  race: RaceRow[] | null
}

type FrameCallback = (now: number, dt: number) => void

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
  scenario: ScenarioId = "small"
  race: RaceRow[] | null = null

  dotsIn: Req[] = []
  dotsOut: Dot[] = []
  events: VisEvent[] = []
  pulses: number[] = []
  history = new Map<number, PodRecord[]>()
  /** grows while running; drives the flowing stripes in the tunnels */
  flow = 0
  /** bumped whenever pods are added or removed so the map re-lays out */
  topoVersion = 0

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

  private hooks: SimHooks = {
    incoming: (req) => {
      if (this.visOn) this.dotsIn.push(req)
    },
    dispatch: (req, pod) => {
      if (!this.visOn) return
      this.dotsOut.push({ slot: pod.slot, t0: this.sim.t, lane: ((h32(`r${req.id}`) % 1000) / 1000) * 2 - 1 })
      const now = performance.now()
      if (now - this.lastPulse > 160) {
        this.lastPulse = now
        this.pulses.push(now)
      }
    },
    error: (pod) => {
      const last = this.lastErr.get(pod.slot) ?? -1e9
      if (this.sim.t - last < 60) return
      this.lastErr.set(pod.slot, this.sim.t)
      this.events.push({ slot: pod.slot, t: this.sim.t, kind: "error" })
    },
    crash: (pod) => {
      this.events.push({ slot: pod.slot, t: this.sim.t, kind: "crash" })
    },
    pool: () => {
      this.topoVersion++
    },
    lbReject: () => {
      this.events.push({ slot: -1, t: this.sim.t, kind: "error" })
    },
  }

  constructor() {
    this.applyScenario("small", false)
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

  /** the pod as it was `delay` ago, which is when requests now arriving on screen reached it */
  podView(p: Pod): PodRecord {
    const h = this.history.get(p.slot)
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
  private emit() {
    this.snap = this.computeSnapshot()
    for (const l of this.listeners) l()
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
    this.sim.setWorkload(id)
    const rate = Math.max(1, Math.round(this.sim.capacity() * 0.65))
    this.sim.setRate(Math.min(rate, WORKLOADS[id].max))
    this.dotsIn = []
    this.changed()
  }
  setRate(r: number) {
    this.sim.setRate(r)
    this.dotsIn = []
    this.changed()
  }
  setSkew(s: number) {
    this.sim.setSkew(s)
    this.changed()
  }
  setPodVcpu(slot: number, v: number) {
    const p = this.pod(slot)
    if (p) this.sim.setVcpu(p, v)
    this.changed()
  }
  setPodMem(slot: number, m: number) {
    const p = this.pod(slot)
    if (p) this.sim.setMem(p, m)
    this.changed()
  }
  setPodWorkers(slot: number, w: number) {
    const p = this.pod(slot)
    if (p) this.sim.setWorkers(p, w)
    this.changed()
  }
  killPod(slot: number) {
    const p = this.pod(slot)
    if (p) this.sim.crash(p, "crash")
    this.emit()
  }
  scaleUp() {
    this.sim.addPod(1, 512)
    this.changed()
  }
  scaleDown() {
    this.sim.removePod()
    this.changed()
  }
  restart() {
    this.start(this.currentConfig(), SCENARIO_BY_ID[this.scenario].crashes)
  }
  applyScenario(id: ScenarioId, emit = true) {
    this.scenario = id
    const s = SCENARIO_BY_ID[id]
    this.start({ alg: this.alg, wl: s.wl, rps: s.rps, skew: s.skew, pods: s.pods.map((p) => ({ ...p })) }, s.crashes, emit)
  }
  currentConfig(): SimConfig {
    return {
      alg: this.alg,
      wl: this.sim.workloadId,
      rps: this.sim.rps,
      skew: this.sim.skew,
      pods: this.sim.pods.filter((p) => !p.removed).map((p) => ({ vcpu: p.vcpu, mem: p.memLimit, workers: p.workers })),
    }
  }

  /* ---------- internals ---------- */
  private pod(slot: number) {
    return this.sim.pods.find((p) => p.slot === slot)
  }
  private changed() {
    this.emit()
    this.raceSoon()
  }
  private raceSoon(ms = 350) {
    clearTimeout(this.raceTimer)
    this.raceTimer = setTimeout(() => {
      const { wl, rps, skew, pods } = this.currentConfig()
      this.race = runRace({ wl, rps, skew, pods })
      this.emit()
    }, ms)
  }
  private start(cfg: SimConfig, crashes?: [number, number][], emit = true) {
    this.visOn = false
    this.dotsIn = []
    this.dotsOut = []
    this.events = []
    this.pulses = []
    this.history.clear()
    this.lastErr.clear()
    this.sim = new Sim(cfg, (Math.random() * 4294967296) >>> 0, this.hooks)
    for (const [t, slot] of crashes ?? []) {
      this.sim.at(PREWARM + t, (S) => {
        const p = S.pods.find((x) => x.slot === slot)
        if (p) S.crash(p, "crash")
      })
    }
    this.sim.step(PREWARM)
    this.sim.restarts = 0
    this.sim.ooms = 0
    for (const p of this.sim.pods) p.restarts = 0
    this.events = []
    this.visOn = true
    this.recordHistory()
    this.topoVersion++
    if (emit) {
      this.emit()
      this.raceSoon(30)
    } else this.raceSoon(30)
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
    for (const p of this.sim.pods) {
      let h = this.history.get(p.slot)
      if (!h) this.history.set(p.slot, (h = []))
      h.push(this.record(p))
      let i = 0
      while (i < h.length - 1 && h[i + 1].t < keepFrom) i++
      if (i) h.splice(0, i)
    }
  }
  private computeSnapshot(): Snapshot {
    const s = this.sim
    const from = s.t - WIN
    const lats: number[] = []
    let err = 0
    let tot = 0
    for (let i = s.resp.length - 1; i >= 0; i--) {
      const r = s.resp[i]
      if (r.t < from) break
      tot++
      if (r.ok) lats.push(r.lat)
      else err++
    }
    lats.sort(byNum)
    const pods: PodRow[] = s.pods.map((p) => ({
      slot: p.slot,
      name: p.name,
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
    const live = pods.filter((p) => !p.removed)
    return {
      running: this.running,
      speed: this.speed,
      alg: this.alg,
      scenario: this.scenario,
      wl: s.workloadId,
      rps: s.rps,
      skew: s.skew,
      capacity: s.capacity(),
      topClientShare: s.zipf[0],
      thr: lats.length / (WIN / 1000),
      p99: quantile(lats, 0.99),
      err: tot ? err / tot : 0,
      ready: live.filter((p) => p.state === "running").length,
      total: live.length,
      restarts: s.restarts,
      ooms: s.ooms,
      pods,
      canScaleUp: s.pods.length < MAXPODS,
      canScaleDown: live.length > 1,
      lastMove: s.lastMove,
      race: this.race,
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
