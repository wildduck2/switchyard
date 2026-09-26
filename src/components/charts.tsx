import { useRef } from "react"

import { alpha, DPR, fitCanvas, rrect, SANS, tokens } from "@/lib/canvas"
import { PREWARM, TL_EVERY, TL_SPAN } from "@/sim/constants"
import { controller, useFrame } from "@/sim/controller"
import { fmtMs } from "@/sim/format"
import type { TimelinePoint } from "@/sim/types"

function niceScale(v: number, maxTicks = 4) {
  for (const s of [1, 2, 5, 10, 20, 25, 50, 100, 200, 250, 500, 1000, 2000, 2500, 5000]) if (v / s <= maxTicks) return { step: s, max: Math.ceil(v / s) * s }
  return { step: 10000, max: Math.ceil(v / 10000) * 10000 }
}

/** p99 latency over the last 20 s, with error-rate bars and event markers */
export function LatencyChart({ height = 190 }: { height?: number }) {
  const ref = useRef<HTMLCanvasElement>(null)
  useFrame(() => {
    const el = ref.current
    if (!el) return
    const W = fitCanvas(el, height)
    const c = el.getContext("2d")
    if (!W || !c) return
    const tk = tokens()
    const sim = controller.sim
    const d = DPR()
    const H = height
    c.setTransform(d, 0, 0, d, 0, 0)
    c.clearRect(0, 0, W, H)
    const L = 48
    const R = 10
    const T = 24
    const B = 20
    const errH = 14
    const errTop = H - B - errH
    const plotB = errTop - 10
    const t0 = sim.t - TL_SPAN
    const X = (t: number) => L + ((t - t0) / TL_SPAN) * (W - L - R)
    const data = sim.timeline.filter((p) => p.t >= t0 - TL_EVERY)
    let mx = 0
    for (const p of data) if (Number.isFinite(p.p99)) mx = Math.max(mx, p.p99)
    const sc = niceScale(Math.max(mx * 1.12, 40))
    const Y = (v: number) => plotB - (v / sc.max) * (plotB - T)

    c.save()
    c.beginPath()
    c.rect(L, 0, W - L - R, H)
    c.clip()
    c.lineWidth = 1
    c.setLineDash([3, 3])
    c.strokeStyle = tk.border
    for (let v = 0; v <= sc.max + 1e-6; v += sc.step) {
      const y = Math.round(Y(v)) + 0.5
      c.beginPath()
      c.moveTo(L, y)
      c.lineTo(W - R, y)
      c.stroke()
    }
    c.setLineDash([])
    const bw = Math.max(1, ((W - L - R) * TL_EVERY) / TL_SPAN - 1.5)
    c.fillStyle = tk.destructive
    for (const p of data) {
      if (p.err <= 0) continue
      const h = Math.max(1.5, Math.min(1, p.err / 0.2) * errH)
      rrect(c, X(p.t) - bw, errTop + errH - h, bw, h, Math.min(1.5, bw / 2))
      c.fill()
    }
    const good = data.filter((p) => Number.isFinite(p.p99))
    const pts = good.map((p) => [X(p.t), Y(Math.min(p.p99, sc.max))] as const)
    if (pts.length > 1) {
      const g = c.createLinearGradient(0, T, 0, plotB)
      g.addColorStop(0, alpha(tk.primary, 0.14))
      g.addColorStop(1, alpha(tk.primary, 0))
      c.beginPath()
      c.moveTo(pts[0][0], plotB)
      for (const [x, y] of pts) c.lineTo(x, y)
      c.lineTo(pts[pts.length - 1][0], plotB)
      c.closePath()
      c.fillStyle = g
      c.fill()
      c.beginPath()
      c.moveTo(pts[0][0], pts[0][1])
      for (const [x, y] of pts) c.lineTo(x, y)
      c.strokeStyle = tk.primary
      c.lineWidth = 2
      c.lineJoin = "round"
      c.stroke()
    }
    markers(c, tk, sim.markers, t0, X, W - R, T, errTop + errH)
    c.restore()

    if (pts.length > 1) {
      const [ex, ey] = pts[pts.length - 1]
      const q = (performance.now() / 1400) % 1
      c.fillStyle = alpha(tk.primary, 0.25 * (1 - q))
      c.beginPath()
      c.arc(ex, ey, 4 + 7 * q, 0, Math.PI * 2)
      c.fill()
      c.fillStyle = tk.primary
      c.strokeStyle = tk.card
      c.lineWidth = 2
      c.beginPath()
      c.arc(ex, ey, 4, 0, Math.PI * 2)
      c.fill()
      c.stroke()
    }
    c.font = `400 11px ${SANS}`
    c.fillStyle = tk.mutedFg
    c.textAlign = "right"
    c.textBaseline = "middle"
    for (let v = sc.step; v <= sc.max + 1e-6; v += sc.step) c.fillText(v >= 1000 ? `${v / 1000}s` : `${v}ms`, L - 8, Math.round(Y(v)))
    c.fillText("errors", L - 8, errTop + errH / 2)
    c.textBaseline = "alphabetic"
    c.textAlign = "left"
    c.fillText("20s ago", L, H - 4)
    c.textAlign = "right"
    c.fillText("now", W - R, H - 4)
    if (good.length) {
      const [a, u] = fmtMs(good[good.length - 1].p99)
      c.font = `600 12px ${SANS}`
      c.fillStyle = tk.fg
      c.fillText(`${a} ${u}`, W - R, 12)
    }
  })
  return <canvas ref={ref} className="block w-full" aria-label="p99 latency over the last 20 seconds" />
}

function markers(
  c: CanvasRenderingContext2D,
  tk: ReturnType<typeof tokens>,
  list: { t: number; label: string }[],
  t0: number,
  X: (t: number) => number,
  right: number,
  top: number,
  bottom: number,
) {
  c.font = `500 11px ${SANS}`
  c.textAlign = "left"
  c.textBaseline = "alphabetic"
  let lastRight = -Infinity
  for (const m of list) {
    if (m.t < t0) continue
    const x = Math.round(X(m.t)) + 0.5
    c.setLineDash([4, 4])
    c.strokeStyle = tk.mutedFg
    c.lineWidth = 1
    c.beginPath()
    c.moveTo(x, top - 8)
    c.lineTo(x, bottom)
    c.stroke()
    c.setLineDash([])
    const tw = c.measureText(m.label).width
    const lx = Math.min(x + 6, right - tw - 6)
    if (lx - 6 < lastRight) continue
    lastRight = lx + tw + 6
    c.fillStyle = tk.card
    c.strokeStyle = tk.border
    rrect(c, lx - 5.5, top - 21.5, tw + 11, 18, 5)
    c.fill()
    c.stroke()
    c.fillStyle = tk.fg
    c.fillText(m.label, lx, top - 8)
  }
}

/** tiny area chart of one timeline series */
export function Sparkline({
  series,
  tone = "primary",
  floor = 0,
  height = 36,
}: {
  series: keyof Omit<TimelinePoint, "t">
  tone?: "primary" | "destructive"
  floor?: number
  height?: number
}) {
  const ref = useRef<HTMLCanvasElement>(null)
  useFrame(() => {
    const el = ref.current
    if (!el) return
    const H = height
    const W = fitCanvas(el, H)
    const c = el.getContext("2d")
    if (!W || !c) return
    const tk = tokens()
    const sim = controller.sim
    const d = DPR()
    c.setTransform(d, 0, 0, d, 0, 0)
    c.clearRect(0, 0, W, H)
    const t0 = sim.t - TL_SPAN
    const data = sim.timeline.filter((p) => p.t >= t0 - TL_EVERY && Number.isFinite(p[series]))
    if (data.length < 2) return
    let mx = floor
    for (const p of data) mx = Math.max(mx, p[series])
    mx = mx * 1.1 || 1
    const X = (t: number) => ((t - t0) / TL_SPAN) * W
    const Y = (v: number) => H - 2 - (v / mx) * (H - 5)
    const col = tone === "destructive" ? tk.destructive : tk.primary
    const g = c.createLinearGradient(0, 0, 0, H)
    g.addColorStop(0, alpha(col, 0.18))
    g.addColorStop(1, alpha(col, 0))
    c.beginPath()
    c.moveTo(X(data[0].t), H)
    for (const p of data) c.lineTo(X(p.t), Y(p[series]))
    c.lineTo(X(data[data.length - 1].t), H)
    c.closePath()
    c.fillStyle = g
    c.fill()
    c.beginPath()
    c.moveTo(X(data[0].t), Y(data[0][series]))
    for (const p of data) c.lineTo(X(p.t), Y(p[series]))
    c.strokeStyle = col
    c.lineWidth = 1.5
    c.lineJoin = "round"
    c.stroke()
  })
  return <canvas ref={ref} className="mt-2 block w-full" style={{ height }} aria-hidden />
}

/** the consistent-hash ring: ticks are virtual nodes, dots are the busiest clients */
export function HashRing({ size = 112 }: { size?: number }) {
  const ref = useRef<HTMLCanvasElement>(null)
  useFrame((now) => {
    const el = ref.current
    const c = el?.getContext("2d")
    if (!el || !c) return
    const d = DPR()
    if (el.width !== size * d) {
      el.width = size * d
      el.height = size * d
    }
    const tk = tokens()
    const sim = controller.sim
    c.setTransform(d, 0, 0, d, 0, 0)
    c.clearRect(0, 0, size, size)
    const cx = size / 2
    const cy = size / 2
    const r = size / 2 - 10
    c.strokeStyle = tk.border
    c.lineWidth = 1
    c.beginPath()
    c.arc(cx, cy, r, 0, Math.PI * 2)
    c.stroke()
    c.lineWidth = 1.75
    for (const e of sim.ring) {
      const a = (e.h / 4294967296) * Math.PI * 2 - Math.PI / 2
      c.strokeStyle = sim.routable(e.pod) ? tk.pod[e.pod.slot % 16] : tk.border
      c.beginPath()
      c.moveTo(cx + Math.cos(a) * (r - 4), cy + Math.sin(a) * (r - 4))
      c.lineTo(cx + Math.cos(a) * (r + 5), cy + Math.sin(a) * (r + 5))
      c.stroke()
    }
    for (let i = 0; i < 5; i++) {
      const share = sim.zipf[i] - (i ? sim.zipf[i - 1] : 0)
      const a = (sim.clientHash[i] / 4294967296) * Math.PI * 2 - Math.PI / 2
      const owner = sim.ringLookup(i)
      const x = cx + Math.cos(a) * (r - 16)
      const y = cy + Math.sin(a) * (r - 16)
      const rad = 1.8 + Math.sqrt(share) * 11
      const q = (now / 1600 + i * 0.2) % 1
      if (owner) {
        c.fillStyle = alpha(tk.pod[owner.slot % 16], 0.3 * (1 - q))
        c.beginPath()
        c.arc(x, y, rad + 5 * q, 0, Math.PI * 2)
        c.fill()
      }
      c.fillStyle = owner ? tk.pod[owner.slot % 16] : tk.mutedFg
      c.beginPath()
      c.arc(x, y, rad, 0, Math.PI * 2)
      c.fill()
    }
  })
  return <canvas ref={ref} style={{ width: size, height: size }} className="shrink-0" aria-label="Hash ring with virtual nodes colored by pod" />
}

/**
 * Request rate (actual and forecast band) against serving capacity, with the
 * replica count underneath. Past 2 minutes on the left, next 30 s on the right.
 */
export function AutoscaleChart({ height = 300 }: { height?: number }) {
  const ref = useRef<HTMLCanvasElement>(null)
  useFrame(() => {
    const el = ref.current
    if (!el) return
    const W = fitCanvas(el, height)
    const c = el.getContext("2d")
    if (!W || !c) return
    const tk = tokens()
    const sim = controller.sim
    const d = DPR()
    const H = height
    c.setTransform(d, 0, 0, d, 0, 0)
    c.clearRect(0, 0, W, H)
    const PAST = 120000
    const FUT = 30000
    const L = 52
    const R = 36
    const T = 26
    const repH = 64
    const gapH = 22
    const plotB = H - 20 - repH - gapH
    const repTop = plotB + gapH
    const repB = H - 20
    const t0 = sim.t - PAST
    const t1 = sim.t + FUT
    const X = (t: number) => L + ((t - t0) / (t1 - t0)) * (W - L - R)
    const rates = sim.rates.filter((r) => r.t >= t0 - 1000)
    const fc = sim.forecast
    let mx = sim.rps
    for (const r of rates) mx = Math.max(mx, r.rps, r.capacity * sim.hpa.target)
    for (const f of fc) mx = Math.max(mx, f.hi)
    const sc = niceScale(mx * 1.08, 4)
    const Y = (v: number) => plotB - (v / sc.max) * (plotB - T)
    let maxRep = 1
    for (const r of rates) maxRep = Math.max(maxRep, r.desired, r.ready)
    maxRep = Math.max(maxRep, sim.hpa.max)
    const RY = (v: number) => repB - (v / maxRep) * (repB - repTop)

    // grid
    c.lineWidth = 1
    c.setLineDash([3, 3])
    c.strokeStyle = tk.border
    for (let v = 0; v <= sc.max + 1e-6; v += sc.step) {
      const y = Math.round(Y(v)) + 0.5
      c.beginPath()
      c.moveTo(L, y)
      c.lineTo(W - R, y)
      c.stroke()
    }
    c.setLineDash([])
    // "now" divider and future shading
    const nx = Math.round(X(sim.t)) + 0.5
    c.fillStyle = alpha(tk.primary, tk.dark ? 0.05 : 0.03)
    c.fillRect(nx, T - 10, W - R - nx, repB - T + 10)
    c.strokeStyle = tk.mutedFg
    c.setLineDash([2, 3])
    c.beginPath()
    c.moveTo(nx, T - 10)
    c.lineTo(nx, repB)
    c.stroke()
    c.setLineDash([])

    // capacity at HPA target (shaded) and at 100%
    if (rates.length > 1) {
      c.beginPath()
      rates.forEach((r, i) => {
        const x = X(r.t)
        const y = Y(r.capacity)
        if (i) c.lineTo(x, y)
        else c.moveTo(x, y)
      })
      c.strokeStyle = alpha(tk.success, 0.9)
      c.lineWidth = 1.5
      c.setLineDash([6, 4])
      c.stroke()
      c.setLineDash([])
    }
    // forecast band
    if (fc.length > 1) {
      c.beginPath()
      c.moveTo(X(fc[0].t), Y(fc[0].hi))
      for (const f of fc) c.lineTo(X(f.t), Y(f.hi))
      for (let i = fc.length - 1; i >= 0; i--) c.lineTo(X(fc[i].t), Y(fc[i].lo))
      c.closePath()
      c.fillStyle = alpha(tk.pod[0], 0.14)
      c.fill()
      c.beginPath()
      const last = rates[rates.length - 1]
      if (last) c.moveTo(X(last.t), Y(last.rps))
      for (const f of fc) c.lineTo(X(f.t), Y(f.v))
      c.strokeStyle = tk.pod[0]
      c.lineWidth = 1.75
      c.setLineDash([5, 4])
      c.stroke()
      c.setLineDash([])
    }
    // actual rate
    if (rates.length > 1) {
      const g = c.createLinearGradient(0, T, 0, plotB)
      g.addColorStop(0, alpha(tk.primary, 0.14))
      g.addColorStop(1, alpha(tk.primary, 0))
      c.beginPath()
      c.moveTo(X(rates[0].t), plotB)
      for (const r of rates) c.lineTo(X(r.t), Y(r.rps))
      c.lineTo(X(rates[rates.length - 1].t), plotB)
      c.closePath()
      c.fillStyle = g
      c.fill()
      c.beginPath()
      rates.forEach((r, i) => (i ? c.lineTo(X(r.t), Y(r.rps)) : c.moveTo(X(r.t), Y(r.rps))))
      c.strokeStyle = tk.primary
      c.lineWidth = 2
      c.lineJoin = "round"
      c.stroke()
    }
    // replicas: desired as outline steps, ready as filled bars
    const bw = Math.max(1, ((W - L - R) * 1000) / (t1 - t0) - 1)
    for (const r of rates) {
      const x = X(r.t) - bw
      c.fillStyle = alpha(tk.pod[1], 0.55)
      c.fillRect(x, RY(r.ready), bw, repB - RY(r.ready))
    }
    if (rates.length > 1) {
      c.beginPath()
      rates.forEach((r, i) => {
        const x = X(r.t)
        const y = RY(r.desired)
        if (i) {
          c.lineTo(x - bw, y)
          c.lineTo(x, y)
        } else c.moveTo(x, y)
      })
      c.strokeStyle = tk.fg
      c.lineWidth = 1.25
      c.stroke()
    }
    c.strokeStyle = tk.border
    c.beginPath()
    c.moveTo(L, repB + 0.5)
    c.lineTo(W - R, repB + 0.5)
    c.stroke()

    markers(c, tk, sim.markers, t0, X, W - R, T, repB)

    // axes labels
    c.font = `400 11px ${SANS}`
    c.fillStyle = tk.mutedFg
    c.textAlign = "right"
    c.textBaseline = "middle"
    for (let v = 0; v <= sc.max + 1e-6; v += sc.step) c.fillText(String(v), L - 8, Math.round(Y(v)))
    c.fillText("pods", L - 8, (repTop + repB) / 2)
    c.textAlign = "left"
    c.fillText(String(maxRep), W - R + 6, repTop + 4)
    c.fillText("0", W - R + 6, repB - 2)
    c.textBaseline = "alphabetic"
    c.fillText("req/s", L, 12)
    const sec = (t: number) => {
      const s = Math.max(0, Math.round((t - PREWARM) / 1000))
      return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`
    }
    c.textAlign = "left"
    c.fillText(sec(t0), L, H - 4)
    c.textAlign = "center"
    c.fillStyle = tk.fg
    c.fillText("now", nx, H - 4)
    c.fillStyle = tk.mutedFg
    c.textAlign = "right"
    c.fillText("+30s", W - R, H - 4)
  })
  return <canvas ref={ref} className="block w-full" aria-label="Request rate, forecast and capacity over time, with pod count" />
}

/** tiny line of an arbitrary series pulled from the sim each frame */
export function MiniSeries({ get, height = 40, tone = "primary", max }: { get: () => number[]; height?: number; tone?: "primary" | "destructive" | "warning"; max?: number }) {
  const ref = useRef<HTMLCanvasElement>(null)
  useFrame(() => {
    const el = ref.current
    if (!el) return
    const W = fitCanvas(el, height)
    const c = el.getContext("2d")
    if (!W || !c) return
    const tk = tokens()
    const d = DPR()
    c.setTransform(d, 0, 0, d, 0, 0)
    c.clearRect(0, 0, W, height)
    const v = get()
    if (v.length < 2) return
    const mx = (max ?? Math.max(...v, 1)) * 1.1
    const col = tone === "destructive" ? tk.destructive : tone === "warning" ? tk.warning : tk.primary
    const X = (i: number) => (i / (v.length - 1)) * W
    const Y = (x: number) => height - 2 - (Math.min(x, mx) / mx) * (height - 5)
    const g = c.createLinearGradient(0, 0, 0, height)
    g.addColorStop(0, alpha(col, 0.18))
    g.addColorStop(1, alpha(col, 0))
    c.beginPath()
    c.moveTo(0, height)
    v.forEach((x, i) => c.lineTo(X(i), Y(x)))
    c.lineTo(W, height)
    c.closePath()
    c.fillStyle = g
    c.fill()
    c.beginPath()
    v.forEach((x, i) => (i ? c.lineTo(X(i), Y(x)) : c.moveTo(X(i), Y(x))))
    c.strokeStyle = col
    c.lineWidth = 1.5
    c.stroke()
  })
  return <canvas ref={ref} className="block w-full" style={{ height }} aria-hidden />
}
