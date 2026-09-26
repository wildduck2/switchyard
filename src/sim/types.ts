export type WorkloadId = "api" | "auth" | "image" | "pdf"
export type ScenarioId = "small" | "crash" | "memory" | "hot"
export type PodState = "running" | "starting" | "oom" | "error" | "terminating"
export type DownReason = "boot" | "oom" | "crash" | null

/** Per-request cost profile of the app running in every pod. */
export interface Workload {
  id: WorkloadId
  name: string
  /** mean CPU time per request, ms */
  cpu: number
  /** mean I/O wait per request (database, object storage), ms */
  io: number
  /** memory held by each request while a worker handles it, MiB */
  mem: number
  /** idle memory of the process, MiB */
  base: number
  /** upper end of the request rate slider, req/s */
  max: number
  /** default worker count per pod */
  workers: number
  hint: string
}

export interface PodSpec {
  vcpu: number
  /** memory limit, MiB */
  mem: number
  workers?: number
}

export interface SimConfig {
  alg: string
  wl: WorkloadId
  rps: number
  skew: number
  pods: PodSpec[]
}

export interface Req {
  id: number
  /** client index, 0 is the busiest client */
  key: number
  cpuW: number
  ioW: number
  /** arrival time at the balancer, sim ms */
  tArr: number
  node: Pod | null
  code: number
  epoch: number
  dead: boolean
  finished: boolean
  retried: boolean
  tq: boolean
  /** virtual finish time in the pod's processor-sharing clock */
  fv: number
  /** 'q' waiting in the pod queue, 'a' holding a worker */
  st: "q" | "a" | null
}

export interface Pod {
  slot: number
  name: string
  vcpu: number
  memLimit: number
  workers: number
  down: boolean
  reason: DownReason
  /** the balancer's view: in the pool or not */
  healthy: boolean
  hcPass: number
  removed: boolean
  active: Set<Req>
  queue: Req[]
  jobs: Req[]
  V: number
  vT: number
  psVer: number
  epoch: number
  /** requests the balancer has sent and not yet seen answered */
  outstanding: number
  restarts: number
  cpuInt: number
  prevCpu: number
  cpuUtil: number[]
  snap: number
}

export interface SimHooks {
  incoming(req: Req): void
  dispatch(req: Req, pod: Pod): void
  error(pod: Pod): void
  crash(pod: Pod): void
  pool(): void
  lbReject(): void
}

export interface TimelinePoint {
  t: number
  p99: number
  err: number
  thr: number
}

export interface TopologyMove {
  label: string
  ring: number
  mod: number
}
