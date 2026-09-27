export interface Tunnel {
  uid: number
  /** vertical center of the pod row */
  y: number
  xs: Float32Array
  ys: Float32Array
  /** cumulative length at each sample */
  cum: Float32Array
  len: number
}

export type Density = "full" | "medium" | "compact"

export interface MapLayout {
  W: number
  H: number
  narrow: boolean
  density: Density
  cy: number
  clientX: number
  lbX: number
  lbR: number
  /** tunnel width */
  tube: number
  qX: number
  qW: number
  stX: number
  stW: number
  stH: number
  tunnels: Map<number, Tunnel>
}

const SAMPLES = 72

export function computeLayout(W: number, uids: number[]): MapLayout {
  const n = Math.max(1, uids.length)
  const narrow = W < 640
  const density: Density = n <= 6 ? "full" : n <= 9 ? "medium" : "compact"
  const stW = narrow ? 128 : 220
  const stH = { full: narrow ? 68 : 78, medium: narrow ? 54 : 60, compact: narrow ? 38 : 42 }[density]
  const gap = { full: narrow ? 14 : 20, medium: 12, compact: 7 }[density]
  const tube = { full: narrow ? 12 : 20, medium: narrow ? 10 : 15, compact: narrow ? 8 : 11 }[density]
  const H = Math.max(300, n * (stH + gap) + 28)
  const pad = narrow ? 2 : 6
  const lbR = narrow ? 20 : 26
  const stX = W - pad - stW
  const qW = narrow ? 44 : 118
  const qX = stX - (narrow ? 10 : 22) - qW
  const cy = H / 2
  const clientX = pad + 12
  const lbX = Math.round(narrow ? Math.max(80, W * 0.2) : Math.min(W * 0.19, 200))
  const top = 14
  const span = H - 28
  const maxA = n === 1 ? 0 : Math.min(Math.PI / 3, 0.2 * (n - 1))
  const tunnels = new Map<number, Tunnel>()

  uids.forEach((uid, i) => {
    const y = top + (span * (i + 0.5)) / n
    const th = n === 1 ? 0 : -maxA + (2 * maxA * i) / (n - 1)
    const sx = lbX + (lbR - 4) * Math.cos(th)
    const sy = cy + (lbR - 4) * Math.sin(th)
    const ex = qX
    const ey = y
    const reach = (ex - sx) * 0.38
    // cubic bezier: leave the balancer along its angle, arrive at the queue level
    const c1x = sx + Math.cos(th) * reach
    const c1y = sy + Math.sin(th) * reach
    const c2x = ex - (ex - sx) * 0.42
    const c2y = ey
    const xs = new Float32Array(SAMPLES + 1)
    const ys = new Float32Array(SAMPLES + 1)
    const cum = new Float32Array(SAMPLES + 1)
    for (let k = 0; k <= SAMPLES; k++) {
      const t = k / SAMPLES
      const u = 1 - t
      xs[k] = u * u * u * sx + 3 * u * u * t * c1x + 3 * u * t * t * c2x + t * t * t * ex
      ys[k] = u * u * u * sy + 3 * u * u * t * c1y + 3 * u * t * t * c2y + t * t * t * ey
      if (k) cum[k] = cum[k - 1] + Math.hypot(xs[k] - xs[k - 1], ys[k] - ys[k - 1])
    }
    tunnels.set(uid, { uid, y, xs, ys, cum, len: cum[SAMPLES] })
  })

  return { W, H, narrow, density, cy, clientX, lbX, lbR, tube, qX, qW, stX, stW, stH, tunnels }
}

/** point, and unit normal, at distance `d` along a tunnel */
export function pointAt(t: Tunnel, d: number): [number, number, number, number] {
  const { xs, ys, cum } = t
  const n = cum.length - 1
  if (d <= 0) return normalAt(t, 0, xs[0], ys[0])
  if (d >= t.len) return normalAt(t, n - 1, xs[n], ys[n])
  let lo = 0
  let hi = n
  while (lo < hi - 1) {
    const m = (lo + hi) >> 1
    if (cum[m] <= d) lo = m
    else hi = m
  }
  const f = (d - cum[lo]) / (cum[hi] - cum[lo] || 1)
  return normalAt(t, lo, xs[lo] + (xs[hi] - xs[lo]) * f, ys[lo] + (ys[hi] - ys[lo]) * f)
}

function normalAt(t: Tunnel, i: number, x: number, y: number): [number, number, number, number] {
  const dx = t.xs[i + 1] - t.xs[i]
  const dy = t.ys[i + 1] - t.ys[i]
  const l = Math.hypot(dx, dy) || 1
  return [x, y, -dy / l, dx / l]
}

export function tracePath(c: CanvasRenderingContext2D, t: Tunnel) {
  c.beginPath()
  c.moveTo(t.xs[0], t.ys[0])
  for (let k = 1; k < t.xs.length; k++) c.lineTo(t.xs[k], t.ys[k])
}
