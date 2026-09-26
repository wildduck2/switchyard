export type WorkloadId = "api" | "auth" | "image" | "pdf"
export type PatternId = "steady" | "daily" | "spike" | "ramp"
export type ReleaseQuality = "healthy" | "slow" | "buggy" | "leak"
export type Strategy = "rolling" | "canary" | "bluegreen"
export type InstanceTypeId = "m6i.large" | "m6i.xlarge" | "c6i.2xlarge" | "r6i.xlarge"
export type PodState = "pending" | "starting" | "running" | "standby" | "oom" | "error" | "lost" | "terminating"
export type DownReason = "pending" | "boot" | "oom" | "crash" | "node" | null
export type EventLevel = "info" | "success" | "warning" | "error"

/** Per-request cost profile of the app running in every pod. */
export interface Workload {
  id: WorkloadId
  name: string
  /** mean CPU time per request, ms */
  cpu: number
  /** mean database time per request when it misses the cache, ms */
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

/** The pod spec a Deployment stamps out. Changing it rolls out a new revision. */
export interface PodTemplate {
  vcpu: number
  /** memory limit, MiB */
  mem: number
  workers: number
}

/** One revision of the app: code version, release quality and pod spec. */
export interface Version {
  revision: number
  /** semver shown in the UI */
  id: string
  /** ReplicaSet hash used in pod names */
  rs: string
  quality: ReleaseQuality
  template: PodTemplate
}

export interface InstanceType {
  id: InstanceTypeId
  vcpu: number
  /** MiB */
  mem: number
  /** USD per hour, on demand */
  price: number
}

export interface Node {
  id: number
  name: string
  zone: string
  type: InstanceType
  /** allocatable after system reservations */
  cpu: number
  mem: number
  /** CPU speed factor; below 1 models a noisy neighbour */
  speed: number
  ready: boolean
  /** being created by the cluster autoscaler */
  provisioning: boolean
  readyAt: number
  emptySince: number
}

export interface NodeSpec {
  zone: string
  type: InstanceTypeId
  speed?: number
}

export interface HpaConfig {
  enabled: boolean
  /** target average CPU, 0..1 */
  target: number
  min: number
  max: number
  /** scale ahead of the traffic forecast */
  predictive: boolean
}

export interface ResilienceConfig {
  /** LB retries on 5xx, 0..3 */
  retries: number
  /** outlier detection: eject a pod after consecutive 5xx */
  outlier: boolean
  /** LB token-bucket limit in req/s, 0 = off */
  rateLimit: number
  /** pods drop requests that waited in queue longer than this, ms, 0 = off */
  shedMs: number
}

export interface DbConfig {
  /** max concurrent queries */
  pool: number
  /** share of requests served from cache, 0..1 */
  cacheHit: number
}

export interface ClusterConfig {
  nodes: NodeSpec[]
  autoscaler: boolean
  nodeType: InstanceTypeId
}

export interface SimConfig {
  alg: string
  wl: WorkloadId
  /** peak request rate, req/s */
  rps: number
  pattern: PatternId
  skew: number
  replicas: number
  template: PodTemplate
  hpa: HpaConfig
  resilience: ResilienceConfig
  db: DbConfig
  cluster: ClusterConfig
}

export interface Req {
  id: number
  /** client index, 0 is the busiest client */
  key: number
  cpuW: number
  ioW: number
  /** arrival time at the balancer, sim ms */
  tArr: number
  pod: Pod | null
  lastPod: Pod | null
  code: number
  epoch: number
  dead: boolean
  finished: boolean
  tq: boolean
  connRetried: boolean
  attempt: number
  /** time it joined the pod queue */
  enq: number
  cacheHit: boolean
  /** touches the table a blocking migration locks */
  locked: boolean
  qStart: number
  fv: number
  st: "q" | "a" | null
}

export interface Pod {
  uid: number
  /** color index */
  slot: number
  name: string
  short: string
  version: Version
  vcpu: number
  memLimit: number
  workers: number
  node: Node | null
  down: boolean
  reason: DownReason
  healthy: boolean
  hcPass: number
  removed: boolean
  /** blue/green: running and healthy but not receiving traffic */
  standby: boolean
  canary: boolean
  active: Set<Req>
  queue: Req[]
  jobs: Req[]
  V: number
  vT: number
  psVer: number
  epoch: number
  outstanding: number
  restarts: number
  cpuInt: number
  prevCpu: number
  cpuUtil: number[]
  snap: number
  /** leaked memory, MiB */
  leak: number
  createdAt: number
  consecErr: number
  ejectedUntil: number
  loggedPending: boolean
}

export type RolloutState = "progressing" | "analyzing" | "paused" | "complete" | "rolledback"

export interface Rollout {
  id: number
  from: Version
  to: Version
  strategy: Strategy
  autoRollback: boolean
  state: RolloutState
  step: string
  progress: number
  startedAt: number
  endedAt: number | null
  reason: string | null
  canaryDone: boolean
  switched: boolean
  analysisUntil: number
}

export interface Migration {
  id: string
  name: string
  /** blocks queries on the table for this long, ms */
  lockMs: number
  /** share of queries that touch the table */
  fraction: number
  duration: number
  /** extra DB load factor while it runs */
  slow: number
  note: string
}

export interface RunningMigration {
  m: Migration
  start: number
  end: number
}

export interface LogEvent {
  t: number
  level: EventLevel
  msg: string
}

export interface SimHooks {
  incoming(req: Req): void
  dispatch(req: Req, pod: Pod): void
  error(pod: Pod): void
  crash(pod: Pod): void
  lbReject(): void
}

export interface TimelinePoint {
  t: number
  p99: number
  err: number
  thr: number
}

export interface RatePoint {
  t: number
  /** client requests per second */
  rps: number
  ready: number
  desired: number
  /** req/s the ready pods can serve at 100% CPU */
  capacity: number
}

export interface ForecastPoint {
  t: number
  v: number
  lo: number
  hi: number
}

export interface TopologyMove {
  label: string
  ring: number
  mod: number
}
