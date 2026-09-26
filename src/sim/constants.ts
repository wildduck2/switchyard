/** balancer to pod network hop, ms */
export const HOP = 1
/** balancer upstream timeout, ms */
export const TIMEOUT = 5000
/** container restart after a crash or OOMKill, ms */
export const RESTART = 3000
/** new pod start-up time, ms */
export const BOOT = 3000
/** terminating pods get this long to drain, ms */
export const GRACE = 10000
/** active health check interval, ms */
export const HC_EVERY = 1000
/** passing checks needed to rejoin the pool */
export const HC_RISE = 2
/** requests a pod will queue before answering 503 */
export const QMAX = 100
/** memory held by a queued request, MiB */
export const QMEM = 0.1
/** virtual nodes per pod on the consistent hash ring */
export const VNODES = 64
export const NCLIENTS = 500
export const MAXPODS = 8

/** window for headline stats, ms */
export const WIN = 3000
/** timeline sample interval, ms */
export const TL_EVERY = 250
/** window each timeline sample covers, ms */
export const TL_WIN = 1000
/** length of the latency chart, ms */
export const TL_SPAN = 20000
/** sim time run before the first frame so the page opens mid-flow, ms */
export const PREWARM = 6000

export const VCPUS = [0.25, 0.5, 1, 2, 4]
export const MEMS = [256, 512, 1024, 2048, 4096]
export const WORKER_OPTIONS = [2, 4, 6, 8, 16, 32, 64, 128]
export const POD_SUFFIX = ["7xk2p", "m4q9d", "c8v3n", "t2w6r", "h5j8s", "b9f1z", "q3l7e", "d6y4g"]
