import type { InstanceType, InstanceTypeId, Migration, PatternId, ReleaseQuality } from "./types"

export { WORKLOADS } from "./workloads"

/** Code quality of a release. Pick "buggy" to watch a canary catch it. */
export const RELEASES: Record<ReleaseQuality, { label: string; cpuMult: number; errRate: number; leak: number; note: string }> = {
  healthy: { label: "Healthy", cpuMult: 1, errRate: 0, leak: 0, note: "Same performance as the current version." },
  slow: { label: "40% more CPU", cpuMult: 1.4, errRate: 0, leak: 0, note: "A slower code path: every request needs 40% more CPU." },
  buggy: { label: "Buggy, 8% errors", cpuMult: 1, errRate: 0.08, leak: 0, note: "8% of requests fail with 500." },
  leak: { label: "Memory leak", cpuMult: 1, errRate: 0, leak: 6, note: "Leaks 6 MiB a second until the pod is OOMKilled." },
}

/** On-demand prices, eu-central-1, rounded */
export const INSTANCE_TYPES: Record<InstanceTypeId, InstanceType> = {
  "m6i.large": { id: "m6i.large", vcpu: 2, mem: 8192, price: 0.115 },
  "m6i.xlarge": { id: "m6i.xlarge", vcpu: 4, mem: 16384, price: 0.23 },
  "c6i.2xlarge": { id: "c6i.2xlarge", vcpu: 8, mem: 16384, price: 0.388 },
  "r6i.xlarge": { id: "r6i.xlarge", vcpu: 4, mem: 32768, price: 0.302 },
}

export const MIGRATIONS: Migration[] = [
  {
    id: "0041_orders_add_column",
    name: "Add nullable column to orders",
    lockMs: 800,
    fraction: 0.5,
    duration: 800,
    slow: 1,
    note: "Metadata-only change. A sub-second lock; queries on orders wait briefly.",
  },
  {
    id: "0042_orders_create_index",
    name: "CREATE INDEX on orders",
    lockMs: 9000,
    fraction: 0.5,
    duration: 9000,
    slow: 1.3,
    note: "Blocks writes to orders for 9 s. Blocked queries hold DB connections and workers, so pods back up.",
  },
  {
    id: "0043_orders_index_concurrently",
    name: "CREATE INDEX CONCURRENTLY",
    lockMs: 0,
    fraction: 0,
    duration: 22000,
    slow: 1.6,
    note: "No lock, but the index build competes for DB I/O for 22 s.",
  },
  {
    id: "0044_backfill_totals",
    name: "Backfill order totals in batches",
    lockMs: 0,
    fraction: 0,
    duration: 30000,
    slow: 1.25,
    note: "Batched updates for 30 s. Mild extra DB load.",
  },
]

export const PATTERNS: Record<PatternId, { label: string; period: number; note: string }> = {
  steady: { label: "Steady", period: 0, note: "Constant rate." },
  daily: { label: "Daily cycle", period: 120, note: "A day compressed into 2 minutes: a morning peak and an evening peak." },
  spike: { label: "Flash spikes", period: 60, note: "Half load, then a 12 s spike to full rate every minute." },
  ramp: { label: "Ramp", period: 90, note: "Climbs from 35% to 100% over 70 s, then drops back." },
}

/** traffic multiplier at time t (seconds), peak = 1 */
export function patternAt(p: PatternId, t: number) {
  switch (p) {
    case "steady":
      return 1
    case "daily": {
      const x = (t / 120) * Math.PI * 2
      return Math.max(0.12, 0.58 + 0.32 * Math.sin(x - Math.PI / 2) + 0.1 * Math.sin(2 * x))
    }
    case "spike": {
      const m = t % 60
      const up = Math.min(1, Math.max(0, (m - 40) / 2))
      const down = Math.min(1, Math.max(0, (54 - m) / 2))
      return 0.5 + 0.5 * Math.min(up, down)
    }
    case "ramp": {
      const m = t % 90
      return m < 70 ? 0.35 + 0.65 * (m / 70) : 0.35
    }
  }
}

export const PATTERN_MAX = 1
