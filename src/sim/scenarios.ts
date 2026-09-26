import { MIGRATIONS } from "./catalog"
import { ZONES } from "./constants"
import type { Sim } from "./engine"
import type { SimConfig } from "./types"

export function defaultConfig(): SimConfig {
  return {
    alg: "rr",
    wl: "api",
    rps: 400,
    pattern: "steady",
    skew: 0.6,
    replicas: 5,
    template: { vcpu: 1, mem: 512, workers: 64 },
    hpa: { enabled: false, target: 0.6, min: 2, max: 12, predictive: false },
    resilience: { retries: 0, outlier: false, rateLimit: 0, shedMs: 0 },
    db: { pool: 120, cacheHit: 0.3 },
    cluster: {
      nodes: ZONES.flatMap((zone) => [
        { zone, type: "m6i.xlarge" as const },
        { zone, type: "m6i.xlarge" as const },
      ]),
      autoscaler: false,
      nodeType: "m6i.xlarge",
    },
  }
}

export interface Scenario {
  id: string
  label: string
  note: string
  /** changes to the default config */
  config?: (c: SimConfig) => void
  /** actions to run, in ms after the scenario starts */
  script?: [number, (sim: Sim) => void][]
}

export const SCENARIOS: Scenario[] = [
  {
    id: "noisy",
    label: "Noisy neighbour",
    note: "Another tenant on one node is stealing half its CPU, so the pod on it runs at half speed. Round robin still sends it an equal share and its queue grows. Least connections and P2C send it less.",
    config: (c) => {
      c.cluster.nodes[2].speed = 0.5
    },
  },
  {
    id: "crash",
    label: "Pod crash",
    note: "A pod crashes 3 s in. The balancer pulls it on the first connection error, retries elsewhere, and adds it back after it restarts and passes 2 health checks.",
    script: [
      [
        3000,
        (s) => {
          const p = s.pods.find((x) => !x.down)
          if (p) s.killPod(p)
        },
      ],
    ],
  },
  {
    id: "memory",
    label: "Memory pressure",
    note: "Each image resize holds 48 MiB. 8 busy workers need 564 MiB, over the 512Mi limit, so pods get OOMKilled. Roll out 1Gi or 6 workers on the Deployments page to fix it.",
    config: (c) => {
      c.wl = "image"
      c.rps = 30
      c.template = { vcpu: 1, mem: 512, workers: 8 }
    },
  },
  {
    id: "hot",
    label: "Hot clients",
    note: "A few clients send most of the traffic. Consistent hashing pins each client to one pod, so whichever pod owns the busiest client fills its queue.",
    config: (c) => {
      c.skew = 1.25
      c.rps = 350
    },
  },
  {
    id: "baddeploy",
    label: "Bad deploy",
    note: "4 s in, v1.5.0 ships with a bug that fails 8% of requests. It goes out as a canary with automatic rollback, so only the canary's share of traffic sees errors before it is rolled back.",
    script: [[4000, (s) => s.deploy({ quality: "buggy", strategy: "canary", autoRollback: true })]],
  },
  {
    id: "spike",
    label: "Traffic spikes",
    note: "Flash spikes every minute. The HPA scales on CPU, but new pods take seconds to start, so the first seconds of each spike queue up. Turn on predictive scaling on the Autoscaling page.",
    config: (c) => {
      c.pattern = "spike"
      c.rps = 800
      c.replicas = 3
      c.hpa = { enabled: true, target: 0.6, min: 3, max: 12, predictive: false }
      c.cluster.autoscaler = true
    },
  },
  {
    id: "daily",
    label: "Daily cycle",
    note: "A day compressed into 2 minutes. Predictive scaling reads the forecast and adds pods before the morning peak instead of after it.",
    config: (c) => {
      c.pattern = "daily"
      c.rps = 800
      c.replicas = 3
      c.hpa = { enabled: true, target: 0.6, min: 2, max: 12, predictive: true }
      c.cluster.autoscaler = true
    },
  },
  {
    id: "zone",
    label: "Zone outage",
    note: "eu-central-1b goes down 5 s in. Its pods are lost; replacements schedule in the other two zones, and the cluster autoscaler adds a node if they do not fit.",
    config: (c) => {
      c.cluster.autoscaler = true
      c.replicas = 6
    },
    script: [[5000, (s) => s.failZone("eu-central-1b")]],
  },
  {
    id: "migration",
    label: "Blocking migration",
    note: "4 s in, a CREATE INDEX locks the orders table for 9 s. Blocked queries hold DB connections and pod workers, so queues fill and requests time out. Compare with the concurrent index build.",
    script: [[4000, (s) => s.runMigration(MIGRATIONS[1])]],
  },
]

export const SCENARIO_BY_ID = Object.fromEntries(SCENARIOS.map((s) => [s.id, s])) as Record<string, Scenario>
