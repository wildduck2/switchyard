/// <reference lib="webworker" />
import { BALANCERS } from "./algorithms"
import { MAXPODS } from "./constants"
import { planPoint, runRace } from "./race"
import type { SimConfig } from "./types"

export type WorkerRequest =
  | { id: number; kind: "race"; cfg: SimConfig }
  | { id: number; kind: "plan"; cfg: SimConfig; rps: number; sloMs: number }

export interface RaceResult {
  id: string
  p99: number
  err: number
  ooms: number
  busiest: number
}

export type WorkerResponse =
  | { id: number; kind: "race"; rows: RaceResult[] }
  | { id: number; kind: "plan-row"; row: ReturnType<typeof planPoint> }
  | { id: number; kind: "plan-done"; best: number | null }

const post = (m: WorkerResponse) => (self as unknown as DedicatedWorkerGlobalScope).postMessage(m)
let latestPlan = 0

self.onmessage = async (e: MessageEvent<WorkerRequest>) => {
  const msg = e.data
  if (msg.kind === "race") {
    const rows = runRace(msg.cfg).map((r) => ({ id: r.balancer.id, p99: r.p99, err: r.err, ooms: r.ooms, busiest: r.busiest }))
    post({ id: msg.id, kind: "race", rows })
    return
  }
  latestPlan = msg.id
  let best: number | null = null
  let extra = 0
  for (let n = 1; n <= MAXPODS; n++) {
    if (latestPlan !== msg.id) return
    const row = planPoint(msg.cfg, n, msg.rps, msg.sloMs)
    post({ id: msg.id, kind: "plan-row", row })
    if (row.meets && best === null) best = n
    if (best !== null && ++extra > 2) break
    // let a newer request in between points
    await new Promise((r) => setTimeout(r, 0))
  }
  post({ id: msg.id, kind: "plan-done", best })
}

export const BALANCER_IDS = BALANCERS.map((b) => b.id)
