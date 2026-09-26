import { BALANCERS, type Balancer } from "./algorithms"
import { INSTANCE_TYPES } from "./catalog"
import { ZONES } from "./constants"
import { Sim } from "./engine"
import type { SimConfig } from "./types"
import { byNum, quantile } from "./util"

export interface RaceRow {
  balancer: Balancer
  p99: number
  err: number
  ooms: number
  /** CPU use of the busiest pod, 0..1 */
  busiest: number
}

function measure(cfg: SimConfig, warm: number, run: number, seed: number) {
  const s = new Sim(cfg, seed)
  s.all = { lat: [], err: 0, n: 0 }
  s.warm = warm
  s.at(warm, (S) => {
    for (const p of S.pods) {
      S.flush(p)
      p.snap = p.cpuInt
    }
  })
  s.step(warm + run)
  let busiest = 0
  let total = 0
  let n = 0
  for (const p of s.pods) {
    s.flush(p)
    const u = (p.cpuInt - p.snap) / (run * Math.max(0.01, s.cap(p)))
    busiest = Math.max(busiest, u)
    total += u
    n++
  }
  s.all.lat.sort(byNum)
  return {
    p99: quantile(s.all.lat, 0.99),
    err: s.all.n ? s.all.err / s.all.n : 0,
    ooms: s.ooms,
    busiest: Math.min(1, busiest),
    avg: n ? Math.min(1, total / n) : 0,
  }
}

/** Replays the same 60 s of traffic through every balancer and ranks them. */
export function runRace(cfg: SimConfig, seed = 424242): RaceRow[] {
  const rows = BALANCERS.map((balancer) => ({ balancer, ...measure({ ...cfg, alg: balancer.id }, 5000, 60000, seed) }))
  const bad = (r: RaceRow) => (r.err > 0.05 ? 1 : 0)
  const p = (r: RaceRow) => (Number.isFinite(r.p99) ? r.p99 : 1e12)
  return rows.sort((a, b) => bad(a) - bad(b) || p(a) - p(b))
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

/** nodes needed for `pods` pods of this spec, at least one per zone */
export function nodesFor(cfg: SimConfig, pods: number) {
  const it = INSTANCE_TYPES[cfg.cluster.nodeType]
  const perNode = Math.max(1, Math.min(Math.floor((it.vcpu * 0.95) / cfg.template.vcpu), Math.floor((it.mem * 0.9) / cfg.template.mem)))
  return { count: Math.max(ZONES.length, Math.ceil(pods / perNode)), price: it.price }
}

/** simulate `pods` replicas at a steady `rps` and report p99, errors and cost */
export function planPoint(base: SimConfig, pods: number, rps: number, sloMs: number, seed = 777): PlanRow {
  const need = nodesFor(base, pods)
  const cfg: SimConfig = {
    ...base,
    rps,
    pattern: "steady",
    replicas: pods,
    hpa: { ...base.hpa, enabled: false },
    cluster: {
      ...base.cluster,
      autoscaler: false,
      nodes: Array.from({ length: need.count }, (_, i) => ({ zone: ZONES[i % ZONES.length], type: base.cluster.nodeType })),
    },
  }
  const m = measure(cfg, 4000, 20000, seed)
  return {
    pods,
    p99: m.p99,
    err: m.err,
    cpu: m.avg,
    nodes: need.count,
    cost: need.count * need.price,
    meets: Number.isFinite(m.p99) && m.p99 <= sloMs && m.err < 0.005,
  }
}
