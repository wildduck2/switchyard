/** balancer to pod network hop, ms */
export const HOP = 1
/** balancer upstream timeout, ms */
export const TIMEOUT = 5000
/** container restart after a crash or OOMKill, ms */
export const RESTART = 3000
/** pod start-up time once scheduled, ms */
export const BOOT = 3000
/** terminating pods get this long to drain, ms */
export const GRACE = 10000
/** pods on a lost node are evicted and replaced after this, ms */
export const EVICT = 5000
/** a new node from the cluster autoscaler takes this long, ms */
export const NODE_PROVISION = 20000
/** a recovered node takes this long to become Ready, ms */
export const NODE_BOOT = 5000
/** cluster autoscaler removes nodes that stayed empty this long, ms */
export const NODE_IDLE = 30000
/** active health check interval, ms */
export const HC_EVERY = 1000
/** passing checks needed to join the pool */
export const HC_RISE = 2
/** deployment controller reconcile interval, ms */
export const CTRL_EVERY = 500
/** HPA sync period, ms */
export const HPA_EVERY = 3000
/** HPA scale-down stabilization window, ms */
export const HPA_STABILIZE = 20000
/** how far ahead predictive scaling looks, ms */
export const HPA_LEAD = 10000
/** canary and blue/green analysis time, ms */
export const ANALYSIS = 12000
/** consecutive 5xx before outlier detection ejects a pod */
export const OUTLIER_CONSEC = 5
/** outlier ejection time, ms */
export const OUTLIER_EJECT = 10000
/** requests a pod will queue before answering 503 */
export const QMAX = 100
/** memory held by a queued request, MiB */
export const QMEM = 0.1
/** virtual nodes per pod on the consistent hash ring */
export const VNODES = 64
export const NCLIENTS = 500
export const MAXPODS = 16
export const MAXNODES = 12

/** window for headline stats, ms */
export const WIN = 3000
/** timeline sample interval, ms */
export const TL_EVERY = 250
/** window each timeline sample covers, ms */
export const TL_WIN = 1000
/** length of the latency chart, ms */
export const TL_SPAN = 20000
/** rate history kept for the forecast, s */
export const RATE_KEEP = 300
/** forecast horizon, s */
export const FORECAST_H = 30
/** sim time run before the first frame so the page opens mid-flow, ms */
export const PREWARM = 6000

export const VCPUS = [0.25, 0.5, 1, 2, 4]
export const MEMS = [256, 512, 1024, 2048, 4096]
export const WORKER_OPTIONS = [2, 4, 6, 8, 16, 32, 64, 128]
export const ZONES = ["eu-central-1a", "eu-central-1b", "eu-central-1c"]
