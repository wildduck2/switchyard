import { BALANCER_BY_ID, type BalancerContext } from "./algorithms"
import {
  BOOT,
  GRACE,
  HC_EVERY,
  HC_RISE,
  HOP,
  MAXPODS,
  NCLIENTS,
  POD_SUFFIX,
  QMAX,
  QMEM,
  RESTART,
  TIMEOUT,
  TL_EVERY,
  TL_SPAN,
  TL_WIN,
  VNODES,
  WIN,
} from "./constants"
import type { DownReason, Pod, Req, SimConfig, SimHooks, TimelinePoint, TopologyMove, Workload, WorkloadId } from "./types"
import { byNum, clamp, h32, Heap, mulberry32, quantile } from "./util"
import { WORKLOADS } from "./workloads"

type ReqEventType = "arr" | "retry" | "recv" | "io" | "resp" | "timeout"
type SimEvent = { t: number; s: number } & (
  | { type: ReqEventType; req: Req }
  | { type: "ps"; pod: Pod; v: number }
  | { type: "hc" | "tl" }
  | { type: "fn"; fn: (sim: Sim) => void }
)
type EventBody = SimEvent extends infer E ? (E extends SimEvent ? Omit<E, "t" | "s"> : never) : never

interface RingEntry {
  h: number
  pod: Pod
}

/**
 * Discrete-event model of a load balancer in front of a set of pods.
 *
 * A pod runs `workers` requests at once. Each running request first waits on
 * I/O, then needs CPU; running requests share the pod's vCPUs (one core at
 * most each). Requests over the worker limit wait in a queue of QMAX, and past
 * that the pod answers 503. Each running request holds `workload.mem` MiB; if
 * memory goes over the limit the pod is OOMKilled and restarts.
 *
 * The balancer drops a pod the moment a connection fails (passive health
 * check), retries that request once elsewhere, and adds the pod back after
 * HC_RISE passing active checks.
 */
export class Sim implements BalancerContext {
  t = 0
  alg: string
  rps: number
  skew: number
  wl: Workload
  pods: Pod[]
  ring: RingEntry[] = []
  clientHash = new Uint32Array(NCLIENTS)
  zipf = new Float64Array(NCLIENTS)

  /** recent responses, for live stats */
  resp: { t: number; lat: number; ok: boolean; slot: number }[] = []
  timeline: TimelinePoint[] = []
  markers: { t: number; alg: string }[] = []
  lastMove: TopologyMove | null = null
  restarts = 0
  ooms = 0
  /** requests arriving within this many ms are generated ahead, so the map can draw them on the way in */
  lookahead = 0
  /** set for head-to-head runs: collects every response after `warm` */
  all: { lat: number[]; err: number; n: number } | null = null
  warm = 0

  private q = new Heap<SimEvent>()
  private seq = 0
  private counter = 0
  private spare: number | null = null
  private rngArr: () => number
  private rngAlg: () => number
  private hooks: SimHooks | null
  private live: boolean
  private pending: Req[] = []
  private horizon = 0
  private nextId = 1
  private ringH = new Uint32Array(0)
  private ringMap = new Int8Array(NCLIENTS)
  private modMap = new Int8Array(NCLIENTS)

  constructor(cfg: SimConfig, seed: number, hooks: SimHooks | null = null) {
    this.rngArr = mulberry32(seed)
    this.rngAlg = mulberry32((seed ^ 0x9e3779b9) >>> 0)
    this.hooks = hooks
    this.live = !!hooks
    this.alg = cfg.alg
    this.rps = cfg.rps
    this.skew = cfg.skew
    this.wl = WORKLOADS[cfg.wl]
    this.pods = cfg.pods.map((p, i) => this.mkPod(i, p.vcpu, p.mem, true, p.workers ?? this.wl.workers))
    for (let i = 0; i < NCLIENTS; i++) this.clientHash[i] = h32(`client-${i}`)
    this.buildZipf()
    this.buildRing()
    this.ringMap = this.mapRing()
    this.modMap = this.mapMod()
    this.push(HC_EVERY, { type: "hc" })
    if (this.live) this.push(TL_EVERY, { type: "tl" })
  }

  /* ---------- BalancerContext ---------- */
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
      if (this.inPool(p)) return p
    }
    return null
  }

  /* ---------- queries ---------- */
  get workloadId(): WorkloadId {
    return this.wl.id
  }
  inPool(p: Pod) {
    return p.healthy && !p.removed
  }
  eligible() {
    return this.pods.filter((p) => this.inPool(p))
  }
  memUsed(p: Pod) {
    return p.down ? 0 : this.wl.base + p.active.size * this.wl.mem + p.queue.length * QMEM
  }
  podState(p: Pod) {
    if (p.removed) return "terminating" as const
    if (p.down) return p.reason === "oom" ? ("oom" as const) : p.reason === "boot" ? ("starting" as const) : ("error" as const)
    return p.healthy ? ("running" as const) : ("starting" as const)
  }
  /** mean CPU use over the last `samples` timeline samples, 0..1 of the pod's vCPUs */
  cpu(p: Pod, samples = 12) {
    const u = p.cpuUtil
    if (!u.length || p.down) return 0
    const k = Math.min(samples, u.length)
    let s = 0
    for (let i = u.length - k; i < u.length; i++) s += u[i]
    return s / k
  }
  capacity() {
    let c = 0
    for (const p of this.pods) if (!p.removed) c += (p.vcpu * 1000) / this.wl.cpu
    return c
  }

  /* ---------- controls ---------- */
  setRate(r: number) {
    this.rps = r
    for (const q of this.pending) q.dead = true
    this.pending = []
    this.horizon = this.t
  }
  setSkew(s: number) {
    this.skew = s
    this.buildZipf()
  }
  setAlg(a: string) {
    if (a === this.alg) return
    this.alg = a
    if (this.live) this.markers.push({ t: this.t, alg: a })
  }
  setWorkload(id: WorkloadId) {
    this.wl = WORKLOADS[id]
    for (const p of this.pods) {
      p.workers = this.wl.workers
      if (this.checkMem(p)) this.pull(p)
    }
  }
  setVcpu(p: Pod, v: number) {
    this.advance(p)
    p.vcpu = v
    this.resched(p)
  }
  setMem(p: Pod, m: number) {
    p.memLimit = m
    this.checkMem(p)
  }
  setWorkers(p: Pod, w: number) {
    p.workers = w
    if (this.checkMem(p)) this.pull(p)
  }
  addPod(vcpu = 1, mem = 512) {
    const used = new Set(this.pods.map((p) => p.slot))
    let s = 0
    while (used.has(s)) s++
    if (s >= MAXPODS) return
    const p = this.mkPod(s, vcpu, mem, false, this.wl.workers)
    this.pods.push(p)
    this.pods.sort((a, b) => a.slot - b.slot)
    this.buildRing()
    this.push(this.t + BOOT, {
      type: "fn",
      fn: (S) => {
        if (p.down && p.reason === "boot") {
          p.down = false
          p.reason = null
          p.vT = S.t
        }
      },
    })
    this.hooks?.pool()
  }
  removePod() {
    const live = this.pods.filter((p) => !p.removed)
    if (live.length <= 1) return
    const p = live[live.length - 1]
    p.removed = true
    this.topology(`${p.name} scaled down`)
    this.push(this.t + GRACE, { type: "fn", fn: (S) => S.purge(p) })
    this.hooks?.pool()
  }
  crash(p: Pod, reason: Exclude<DownReason, "boot" | null>) {
    if (p.down) return
    this.advance(p)
    p.down = true
    p.reason = reason
    p.epoch++
    p.restarts++
    if (this.t >= this.warm) {
      this.restarts++
      if (reason === "oom") this.ooms++
    }
    // open connections get reset; the balancer sees that and stops routing here
    this.eject(p, reason === "oom" ? "was OOMKilled" : "crashed")
    this.dropAll(p)
    const ep = p.epoch
    this.push(this.t + RESTART, {
      type: "fn",
      fn: (S) => {
        if (p.epoch === ep && p.down && !p.removed) {
          p.down = false
          p.reason = null
          p.vT = S.t
          p.hcPass = 0
        }
      },
    })
    this.hooks?.crash(p)
  }
  /** bring a pod's CPU accounting up to the current time */
  flush(p: Pod) {
    this.advance(p)
  }
  at(t: number, fn: (sim: Sim) => void) {
    this.push(t, { type: "fn", fn })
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

  /* ---------- internals ---------- */
  private mkPod(slot: number, vcpu: number, mem: number, up: boolean, workers: number): Pod {
    return {
      slot,
      name: `api-${POD_SUFFIX[slot]}`,
      vcpu,
      memLimit: mem,
      workers,
      down: !up,
      reason: up ? null : "boot",
      healthy: up,
      hcPass: 0,
      removed: false,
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
    }
  }
  private push(t: number, body: EventBody) {
    this.q.push({ t, s: this.seq++, ...body } as SimEvent)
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
  /** lognormal with mean 1 */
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
  private buildRing() {
    const e: RingEntry[] = []
    for (const pod of this.pods) for (let v = 0; v < VNODES; v++) e.push({ h: h32(`${pod.name}#${v}`), pod })
    e.sort((a, b) => a.h - b.h)
    this.ring = e
    this.ringH = Uint32Array.from(e, (x) => x.h)
  }
  private mapRing() {
    const m = new Int8Array(NCLIENTS)
    for (let i = 0; i < NCLIENTS; i++) m[i] = this.ringLookup(i)?.slot ?? -1
    return m
  }
  private mapMod() {
    const E = this.eligible()
    const m = new Int8Array(NCLIENTS)
    for (let i = 0; i < NCLIENTS; i++) m[i] = E.length ? E[this.clientHash[i] % E.length].slot : -1
    return m
  }
  private topology(label: string) {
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
  private genArrivals(until: number) {
    if (this.rps <= 0) return
    while (this.horizon <= until) {
      const t = this.horizon + (-Math.log(1 - this.rngArr()) * 1000) / this.rps
      this.horizon = t
      const req: Req = {
        id: this.nextId++,
        key: this.sampleClient(),
        cpuW: this.logn(0.6),
        ioW: this.logn(0.5),
        tArr: t,
        node: null,
        code: 0,
        epoch: 0,
        dead: false,
        finished: false,
        retried: false,
        tq: false,
        fv: 0,
        st: null,
      }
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
      case "tl":
        this.sample()
        this.push(this.t + TL_EVERY, { type: "tl" })
        break
      case "fn":
        e.fn(this)
        break
    }
  }
  private dispatch(req: Req) {
    const E = this.eligible()
    const pod = E.length ? (BALANCER_BY_ID[this.alg] ?? BALANCER_BY_ID.rr).pick(this, req, E) : null
    if (!pod) {
      req.code = 503
      req.finished = true
      this.record(req)
      this.hooks?.lbReject()
      return
    }
    req.node = pod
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
    this.topology(`${p.name} ${why}`)
  }
  private recv(req: Req) {
    if (req.finished || !req.node) return
    const p = req.node
    if (p.down) {
      // passive health check: connection refused, drop the pod and retry once
      this.eject(p, "left the pool")
      if (!req.retried) {
        req.retried = true
        p.outstanding--
        req.node = null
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
      p.queue.push(req)
    } else {
      req.code = 503
      this.push(this.t + HOP, { type: "resp", req })
      this.hooks?.error(p)
    }
  }
  private begin(p: Pod, req: Req) {
    req.st = "a"
    p.active.add(req)
    if (!this.checkMem(p)) return false
    this.push(this.t + this.wl.io * req.ioW, { type: "io", req })
    return true
  }
  private pull(p: Pod) {
    while (!p.down && p.active.size < p.workers && p.queue.length) {
      const r = p.queue.shift()!
      r.st = null
      if (r.finished) continue
      if (!this.begin(p, r)) return
    }
  }
  private checkMem(p: Pod) {
    if (!p.down && this.memUsed(p) > p.memLimit) {
      this.crash(p, "oom")
      return false
    }
    return true
  }
  /** processor sharing: advance the pod's virtual work clock to now */
  private advance(p: Pod) {
    const dt = this.t - p.vT
    const k = p.jobs.length
    if (k && dt > 0) {
      p.cpuInt += Math.min(p.vcpu, k) * dt
      p.V += Math.min(1, p.vcpu / k) * dt
    }
    p.vT = this.t
  }
  private resched(p: Pod) {
    p.psVer++
    if (p.down || !p.jobs.length) return
    const r = Math.min(1, p.vcpu / p.jobs.length)
    this.push(this.t + Math.max(0, p.jobs[0].fv - p.V) / r, { type: "ps", pod: p, v: p.psVer })
  }
  private ioDone(req: Req) {
    const p = req.node
    if (!p || req.epoch !== p.epoch || p.down) return
    this.advance(p)
    req.fv = p.V + this.wl.cpu * req.cpuW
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
    while (J.length && J[0].fv <= p.V + 1e-6) {
      const r = J.shift()!
      p.active.delete(r)
      r.st = null
      r.code = 200
      this.push(this.t + HOP, { type: "resp", req: r })
    }
    this.resched(p)
    this.pull(p)
  }
  private respond(req: Req) {
    if (req.finished) return
    req.finished = true
    if (req.node) req.node.outstanding--
    this.record(req)
  }
  private timeout(req: Req) {
    if (req.finished) return
    req.finished = true
    req.code = 504
    const p = req.node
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
    if (this.live) this.resp.push({ t: this.t, lat, ok, slot: req.node ? req.node.slot : -1 })
    if (this.all && this.t >= this.warm) {
      this.all.n++
      if (ok) this.all.lat.push(lat)
      else this.all.err++
    }
  }
  private dropAll(p: Pod) {
    for (const r of p.active) {
      if (!r.finished) {
        r.code = 502
        this.push(this.t + HOP, { type: "resp", req: r })
      }
      r.st = null
    }
    for (const r of p.queue) {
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
  private purge(p: Pod) {
    const i = this.pods.indexOf(p)
    if (i < 0) return
    this.dropAll(p)
    p.down = true
    p.epoch++
    this.pods.splice(i, 1)
    this.buildRing()
    this.hooks?.pool()
  }
  private healthCheck() {
    let label: string | null = null
    for (const p of this.pods) {
      if (p.removed) continue
      if (p.down) {
        p.hcPass = 0
        if (p.healthy) {
          p.healthy = false
          label = `${p.name} left the pool`
        }
      } else {
        p.hcPass++
        if (!p.healthy && p.hcPass >= HC_RISE) {
          p.healthy = true
          label = `${p.name} joined the pool`
        }
      }
    }
    if (label) this.topology(label)
  }
  private sample() {
    for (const p of [...this.pods]) {
      this.advance(p)
      const u = (p.cpuInt - p.prevCpu) / (TL_EVERY * p.vcpu)
      p.prevCpu = p.cpuInt
      p.cpuUtil.push(clamp(u, 0, 1))
      if (p.cpuUtil.length > WIN / TL_EVERY) p.cpuUtil.shift()
      if (p.removed && p.active.size + p.queue.length === 0 && p.outstanding === 0) this.purge(p)
    }
    const from = this.t - TL_WIN
    const lats: number[] = []
    let err = 0
    let tot = 0
    for (let i = this.resp.length - 1; i >= 0; i--) {
      const r = this.resp[i]
      if (r.t < from) break
      tot++
      if (r.ok) lats.push(r.lat)
      else err++
    }
    lats.sort(byNum)
    this.timeline.push({ t: this.t, p99: quantile(lats, 0.99), err: tot ? err / tot : 0, thr: lats.length / (TL_WIN / 1000) })
    const cut = this.t - TL_SPAN - 1000
    while (this.timeline.length && this.timeline[0].t < cut) this.timeline.shift()
    while (this.markers.length && this.markers[0].t < cut) this.markers.shift()
    const keep = this.t - WIN - 1000
    let i = 0
    while (i < this.resp.length && this.resp[i].t < keep) i++
    if (i) this.resp.splice(0, i)
  }
}
