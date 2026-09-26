import { BALANCERS, type Balancer } from "./algorithms"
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

const WARM = 5000
const RUN = 60000

/** Replays the same 60 s of traffic through every balancer and ranks them. */
export function runRace(cfg: Omit<SimConfig, "alg">, seed = 424242): RaceRow[] {
  const rows = BALANCERS.map((balancer) => {
    const s = new Sim({ ...cfg, alg: balancer.id }, seed)
    s.all = { lat: [], err: 0, n: 0 }
    s.warm = WARM
    s.at(WARM, (S) => {
      for (const p of S.pods) {
        S.flush(p)
        p.snap = p.cpuInt
      }
    })
    s.step(WARM + RUN)
    let busiest = 0
    for (const p of s.pods) {
      s.flush(p)
      busiest = Math.max(busiest, (p.cpuInt - p.snap) / (RUN * p.vcpu))
    }
    s.all.lat.sort(byNum)
    return {
      balancer,
      p99: quantile(s.all.lat, 0.99),
      err: s.all.n ? s.all.err / s.all.n : 0,
      ooms: s.ooms,
      busiest,
    }
  })
  const bad = (r: RaceRow) => (r.err > 0.05 ? 1 : 0)
  const p = (r: RaceRow) => (Number.isFinite(r.p99) ? r.p99 : 1e12)
  return rows.sort((a, b) => bad(a) - bad(b) || p(a) - p(b))
}
