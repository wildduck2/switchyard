import type { PodSpec, ScenarioId, WorkloadId } from "./types"

export interface Scenario {
  id: ScenarioId
  label: string
  note: string
  wl: WorkloadId
  rps: number
  skew: number
  pods: PodSpec[]
  /** [ms after start, pod slot] pairs to crash */
  crashes?: [number, number][]
}

const pod = (vcpu: number, mem: number): PodSpec => ({ vcpu, mem })
const five = () => [pod(1, 512), pod(1, 512), pod(1, 512), pod(1, 512), pod(1, 512)]

export const SCENARIOS: Scenario[] = [
  {
    id: "small",
    label: "Undersized pod",
    note: "api-c8v3n has half a vCPU. Round robin still gives it an equal share, so its workers stay full, its queue grows, and it starts answering 503.",
    wl: "api",
    rps: 400,
    skew: 0.6,
    pods: [pod(1, 512), pod(1, 512), pod(0.5, 512), pod(1, 512), pod(1, 512)],
  },
  {
    id: "crash",
    label: "Pod crash",
    note: "A pod crashes 3 s in. The balancer drops it on the first connection error, retries elsewhere, and adds it back once it restarts.",
    wl: "api",
    rps: 400,
    skew: 0.6,
    pods: five(),
    crashes: [[3000, 1]],
  },
  {
    id: "memory",
    label: "Memory pressure",
    note: "Each resize holds 48 MiB. 8 busy workers need 564 MiB, over the 512Mi limit, so pods get OOMKilled. Set workers to 6 or memory to 1Gi.",
    wl: "image",
    rps: 26,
    skew: 0.6,
    pods: five(),
  },
  {
    id: "hot",
    label: "Hot clients",
    note: "A few clients send most of the traffic. Consistent hashing pins each one to a pod, so the pod with the busiest client fills its queue.",
    wl: "api",
    rps: 350,
    skew: 1.25,
    pods: five(),
  },
]

export const SCENARIO_BY_ID = Object.fromEntries(SCENARIOS.map((s) => [s.id, s])) as Record<ScenarioId, Scenario>
