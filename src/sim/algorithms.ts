import type { Pod, Req } from "./types"

/** What a balancer can see when it picks a pod. */
export interface BalancerContext {
  /** a counter that goes up by one on every call, for rotation */
  next(): number
  /** seeded random number in [0, 1) */
  random(): number
  /** first pod in the pool clockwise from a client's hash on the ring */
  ringLookup(clientKey: number): Pod | null
}

export interface Balancer {
  id: string
  name: string
  /** label drawn under the balancer on the map */
  short: string
  description: string
  /**
   * Pick a pod for this request. `pods` holds only pods in the pool, and is
   * never empty. `pod.outstanding` is the balancer's count of requests sent
   * to a pod and not yet answered.
   */
  pick(ctx: BalancerContext, req: Req, pods: Pod[]): Pod | null
}

export const BALANCERS: Balancer[] = [
  {
    id: "rr",
    name: "Round robin",
    short: "round robin",
    description: "Takes turns. Ignores load.",
    pick: (ctx, _req, pods) => pods[ctx.next() % pods.length],
  },
  {
    id: "lc",
    name: "Least connections",
    short: "least conn",
    description: "Fewest requests in flight wins.",
    pick: (ctx, _req, pods) => {
      const off = ctx.next() % pods.length
      let best: Pod | null = null
      for (let i = 0; i < pods.length; i++) {
        const p = pods[(i + off) % pods.length]
        if (!best || p.outstanding < best.outstanding) best = p
      }
      return best
    },
  },
  {
    id: "p2c",
    name: "Power of two choices",
    short: "P2C",
    description: "Less busy of two random pods.",
    pick: (ctx, _req, pods) => {
      if (pods.length === 1) return pods[0]
      const i = Math.floor(ctx.random() * pods.length)
      let j = Math.floor(ctx.random() * (pods.length - 1))
      if (j >= i) j++
      return pods[i].outstanding <= pods[j].outstanding ? pods[i] : pods[j]
    },
  },
  {
    id: "ch",
    name: "Consistent hashing",
    short: "consistent hash",
    description: "Same client, same pod.",
    pick: (ctx, req) => ctx.ringLookup(req.key),
  },
]

export const BALANCER_BY_ID: Record<string, Balancer> = Object.fromEntries(BALANCERS.map((b) => [b.id, b]))
