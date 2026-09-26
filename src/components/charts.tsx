import { useRef } from "react"

import { alpha, DPR, fitCanvas, rrect, SANS, tokens } from "@/lib/canvas"
import { BALANCER_BY_ID } from "@/sim/algorithms"
import { TL_EVERY, TL_SPAN } from "@/sim/constants"
import { controller, useFrame } from "@/sim/controller"
import { fmtMs } from "@/sim/format"
import type { TimelinePoint } from "@/sim/types"

function niceScale(v: number) {
  for (const s of [10, 20, 25, 50, 100, 200, 250, 500, 1000, 2000, 2500]) if (v / s <= 4) return { step: s, max: Math.ceil(v / s) * s }
  return { step: 5000, max: Math.ceil(v / 5000) * 5000 }
}

/** p99 latency over the last 20 s, with error-rate bars and algorithm-switch markers */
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
    c.font = `500 11px ${SANS}`
    c.textAlign = "left"
    c.textBaseline = "alphabetic"
    for (const m of sim.markers) {
      if (m.t < t0) continue
      const x = Math.round(X(m.t)) + 0.5
      c.setLineDash([4, 4])
      c.strokeStyle = tk.mutedFg
      c.beginPath()
      c.moveTo(x, T - 8)
      c.lineTo(x, errTop + errH)
      c.stroke()
      c.setLineDash([])
      const label = BALANCER_BY_ID[m.alg]?.short ?? m.alg
      const tw = c.measureText(label).width
      const lx = Math.min(x + 6, W - R - tw - 6)
      c.fillStyle = tk.card
      c.strokeStyle = tk.border
      rrect(c, lx - 5.5, T - 21.5, tw + 11, 18, 5)
      c.fill()
      c.stroke()
      c.fillStyle = tk.fg
      c.fillText(label, lx, T - 8)
    }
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
    for (let v = 0; v <= sc.max + 1e-6; v += sc.step) c.fillText(v >= 1000 ? `${v / 1000}s` : `${v}ms`, L - 8, Math.round(Y(v)))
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

/** tiny area chart of one timeline series */
export function Sparkline({
  series,
  tone = "primary",
  floor = 0,
}: {
  series: keyof Omit<TimelinePoint, "t">
  tone?: "primary" | "destructive"
  floor?: number
}) {
  const ref = useRef<HTMLCanvasElement>(null)
  useFrame(() => {
    const el = ref.current
    if (!el) return
    const H = 36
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
  return <canvas ref={ref} className="mt-2 block h-9 w-full" aria-hidden />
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
      c.strokeStyle = sim.inPool(e.pod) ? tk.pod[e.pod.slot] : tk.border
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
        c.fillStyle = alpha(tk.pod[owner.slot], 0.3 * (1 - q))
        c.beginPath()
        c.arc(x, y, rad + 5 * q, 0, Math.PI * 2)
        c.fill()
      }
      c.fillStyle = owner ? tk.pod[owner.slot] : tk.mutedFg
      c.beginPath()
      c.arc(x, y, rad, 0, Math.PI * 2)
      c.fill()
    }
  })
  return <canvas ref={ref} style={{ width: size, height: size }} className="shrink-0" aria-label="Hash ring with virtual nodes colored by pod" />
}
