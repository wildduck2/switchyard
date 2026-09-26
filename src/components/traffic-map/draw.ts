import { alpha, DPR, MONO, rrect, SANS, tokens, type Tokens } from "@/lib/canvas"
import { BALANCER_BY_ID } from "@/sim/algorithms"
import { POD_SUFFIX, QMAX } from "@/sim/constants"
import type { SimController } from "@/sim/controller"
import type { Pod } from "@/sim/types"
import { clamp } from "@/sim/util"
import { pointAt, tracePath, type MapLayout } from "./layout"

const TAU = Math.PI * 2

/** per-pod values that animate smoothly between frames */
export interface PodVis {
  open: number
  cpu: number
  mem: number
  busy: number
  crashAt: number
}

const LABEL: Record<string, string> = {
  running: "Running",
  starting: "Starting",
  oom: "OOMKilled",
  error: "Crashed",
  terminating: "Terminating",
}

function bead(c: CanvasRenderingContext2D, x: number, y: number, r: number, col: string, glow: boolean) {
  if (glow) {
    c.fillStyle = alpha(col, 0.2)
    c.beginPath()
    c.arc(x, y, r + 3, 0, TAU)
    c.fill()
  }
  c.fillStyle = col
  c.beginPath()
  c.arc(x, y, r, 0, TAU)
  c.fill()
  c.fillStyle = "rgba(255,255,255,0.55)"
  c.beginPath()
  c.arc(x - r * 0.3, y - r * 0.3, r * 0.38, 0, TAU)
  c.fill()
}

/** a tunnel: tinted body with colored walls and slow flow stripes; a dashed guide when closed */
function tube(c: CanvasRenderingContext2D, tk: Tokens, w: number, col: string, open: number, flow: number) {
  c.lineCap = "round"
  c.lineJoin = "round"
  if (open < 0.99) {
    c.save()
    c.globalAlpha = 1 - open
    c.setLineDash([4, 7])
    c.strokeStyle = tk.mutedFg
    c.lineWidth = 1.5
    c.stroke()
    c.restore()
  }
  if (open > 0.01) {
    c.save()
    c.globalAlpha = open
    c.strokeStyle = alpha(col, tk.dark ? 0.6 : 0.5)
    c.lineWidth = w + 2
    c.stroke()
    c.strokeStyle = tk.card
    c.lineWidth = w
    c.stroke()
    c.strokeStyle = alpha(col, tk.dark ? 0.16 : 0.1)
    c.stroke()
    c.setLineDash([2, 22])
    c.lineDashOffset = -flow * 0.05
    c.strokeStyle = alpha(col, 0.35)
    c.lineWidth = 2
    c.stroke()
    c.restore()
  }
}

function meter(c: CanvasRenderingContext2D, tk: Tokens, x: number, y: number, w: number, frac: number, col: string, h = 5) {
  c.fillStyle = tk.muted
  rrect(c, x, y, w, h, h / 2)
  c.fill()
  if (frac > 0.005) {
    c.fillStyle = col
    rrect(c, x, y, Math.max(h, w * Math.min(1, frac)), h, h / 2)
    c.fill()
  }
}

function xMark(c: CanvasRenderingContext2D, x: number, y: number, s: number) {
  c.beginPath()
  c.moveTo(x - s, y - s)
  c.lineTo(x + s, y + s)
  c.moveTo(x + s, y - s)
  c.lineTo(x - s, y + s)
  c.stroke()
}

export function drawMap(
  c: CanvasRenderingContext2D,
  L: MapLayout,
  ctl: SimController,
  vis: Map<number, PodVis>,
  now: number,
  dt: number,
) {
  const sim = ctl.sim
  const tk = tokens()
  const d = DPR()
  c.setTransform(d, 0, 0, d, 0, 0)
  c.clearRect(0, 0, L.W, L.H)
  const ease = 1 - Math.pow(0.001, dt / 1000)
  const delay = ctl.delay

  const V = (p: Pod) => {
    let v = vis.get(p.slot)
    if (!v) vis.set(p.slot, (v = { open: 1, cpu: 0, mem: 0, busy: 0, crashAt: -1e9 }))
    return v
  }

  // events become visible when the requests that caused them arrive on screen
  let lbFlash = -1e9
  for (const ev of ctl.events) {
    if (ev.shownAt === undefined && (ev.slot < 0 || sim.t >= ev.t + delay)) {
      ev.shownAt = now
      if (ev.kind === "crash") {
        const p = sim.pods.find((x) => x.slot === ev.slot)
        if (p) V(p).crashAt = now
      }
    }
    if (ev.slot < 0 && ev.shownAt !== undefined) lbFlash = Math.max(lbFlash, ev.shownAt)
  }
  ctl.events = ctl.events.filter((ev) => ev.shownAt === undefined || now - ev.shownAt < 800)

  const views = new Map(sim.pods.map((p) => [p.slot, ctl.podView(p)]))

  /* ---------- tunnels ---------- */
  for (const p of sim.pods) {
    const t = L.tunnels.get(p.slot)
    if (!t) continue
    const v = V(p)
    const view = views.get(p.slot)!
    const target = sim.inPool(p) || view.inPool ? 1 : 0
    v.open += (target - v.open) * Math.min(1, ease * 3)
    tracePath(c, t)
    tube(c, tk, L.tube, tk.pod[p.slot], v.open, ctl.flow)
  }

  /* ---------- trunk from clients ---------- */
  const tx0 = L.clientX + 16
  const tx1 = L.lbX - L.lbR + 2
  c.beginPath()
  c.moveTo(tx0, L.cy)
  c.lineTo(tx1, L.cy)
  tube(c, tk, L.tube, tk.mutedFg, 1, ctl.flow)
  c.fillStyle = tk.mutedFg
  for (const dy of [-11, 0, 11]) {
    c.beginPath()
    c.arc(L.clientX, L.cy + dy, 3.2, 0, TAU)
    c.fill()
  }
  c.font = `500 11px ${SANS}`
  c.textAlign = "left"
  c.textBaseline = "alphabetic"
  c.fillText("Clients", L.clientX - 8, L.cy - L.tube / 2 - 12)

  /* ---------- queues and connectors ---------- */
  const qh = L.tube + 6
  for (const p of sim.pods) {
    const t = L.tunnels.get(p.slot)
    if (!t) continue
    const v = V(p)
    const view = views.get(p.slot)!
    const col = tk.pod[p.slot]
    const y = t.y
    c.beginPath()
    c.moveTo(L.qX + L.qW - 2, y)
    c.lineTo(L.stX + 2, y)
    tube(c, tk, L.tube * 0.7, col, v.open, ctl.flow)

    const q = view.queue
    const full = q >= QMAX
    const qy = y - qh / 2
    c.fillStyle = tk.card
    rrect(c, L.qX + 0.5, qy + 0.5, L.qW - 1, qh - 1, qh / 2)
    c.fill()
    c.strokeStyle = full ? tk.destructive : q ? alpha(col, 0.6) : tk.border
    c.lineWidth = full ? 1.5 : 1
    c.stroke()
    if (q) {
      c.fillStyle = alpha(full ? tk.destructive : col, 0.1)
      c.fill()
      const r = L.narrow ? 2.6 : 3.3
      const step = r * 2 + 2.4
      const cap = Math.floor((L.qW - 10) / step)
      const shown = q > cap ? cap - 3 : q
      for (let i = 0; i < shown; i++) bead(c, L.qX + L.qW - 6 - r - i * step, y, r, full ? tk.destructive : col, false)
      if (q > cap) {
        c.font = `600 10px ${SANS}`
        c.textAlign = "left"
        c.textBaseline = "middle"
        c.fillStyle = full ? tk.destructive : col
        c.fillText(`+${q - shown}`, L.qX + 7, y + 0.5)
        c.textBaseline = "alphabetic"
      }
    }
    c.font = `500 10.5px ${SANS}`
    c.textAlign = "right"
    c.fillStyle = full ? tk.destructive : q ? tk.mutedFg : alpha(tk.mutedFg, 0.55)
    c.fillText(full ? "Queue full" : q ? `${q} queued` : "queue", L.qX + L.qW - 4, qy - 6)
  }

  /* ---------- pods ---------- */
  for (const p of sim.pods) {
    const t = L.tunnels.get(p.slot)
    if (!t) continue
    const v = V(p)
    const view = views.get(p.slot)!
    const s = view.state
    const col = tk.pod[p.slot]
    const bad = s === "oom" || s === "error"
    const since = now - v.crashAt
    const shake = since < 450 ? Math.sin(since / 22) * 4 * (1 - since / 450) : 0
    const x = L.stX + shake
    const y = t.y - L.stH / 2
    const W = L.stW
    const down = bad
    v.cpu += (view.cpu - v.cpu) * ease
    v.mem += (view.mem - v.mem) * ease
    v.busy += (view.active - v.busy) * Math.min(1, ease * 2)

    if (since < 700) {
      const q = since / 700
      c.save()
      c.globalAlpha = (1 - q) * 0.35
      c.fillStyle = tk.destructive
      rrect(c, x - 7 * q, y - 7 * q, W + 14 * q, L.stH + 14 * q, 12)
      c.fill()
      c.restore()
    }
    c.save()
    if (bad || s === "terminating") c.globalAlpha = 0.75
    c.fillStyle = tk.card
    c.strokeStyle = bad ? tk.destructive : tk.border
    c.lineWidth = bad ? 1.5 : 1
    rrect(c, x + 0.5, y + 0.5, W - 1, L.stH - 1, 10)
    c.fill()
    c.stroke()

    // header
    const dx = x + 15
    const dy = y + 16
    if (s === "running") {
      const q = (now / 1800 + p.slot * 0.19) % 1
      c.fillStyle = alpha(col, 0.4 * (1 - q))
      c.beginPath()
      c.arc(dx, dy, 4 + 6 * q, 0, TAU)
      c.fill()
      c.fillStyle = col
    } else if (s === "starting") c.fillStyle = alpha(tk.warning, 0.35 + 0.65 * Math.abs(Math.sin(now / 260)))
    else c.fillStyle = bad ? tk.destructive : tk.mutedFg
    c.beginPath()
    c.arc(dx, dy, 4, 0, TAU)
    c.fill()
    c.font = `500 12px ${MONO}`
    c.textAlign = "left"
    c.fillStyle = bad ? tk.mutedFg : tk.fg
    c.fillText(L.narrow ? POD_SUFFIX[p.slot] : p.name, x + 25, y + 20)
    c.textAlign = "right"
    if (s !== "running") {
      c.font = `500 11px ${SANS}`
      c.fillStyle = bad ? tk.destructive : s === "starting" ? tk.warning : tk.mutedFg
      c.fillText(LABEL[s], x + W - 10, y + 20)
    } else {
      c.font = `600 11px ${MONO}`
      c.fillStyle = view.active >= p.workers ? tk.fg : tk.mutedFg
      c.fillText(L.narrow ? `${view.active}/${p.workers}` : `${view.active}/${p.workers} busy`, x + W - 10, y + 20)
    }

    // worker slots, grouped into at most 16 segments
    const S = Math.min(p.workers, 16)
    const per = p.workers / S
    const gap = S > 8 ? 2 : 3
    const wx = x + 10
    const wy = y + 29
    const ww = W - 20
    const wh = 9
    const segW = (ww - gap * (S - 1)) / S
    for (let i = 0; i < S; i++) {
      const sx = wx + i * (segW + gap)
      const f = down ? 0 : clamp((v.busy - i * per) / per, 0, 1)
      c.fillStyle = tk.muted
      rrect(c, sx, wy, segW, wh, 2)
      c.fill()
      if (f > 0.02) {
        c.fillStyle = col
        rrect(c, sx, wy, segW * f, wh, 2)
        c.fill()
      }
    }

    // CPU and memory
    const mf = v.mem / p.memLimit
    const bx = x + (L.narrow ? 36 : 40)
    const bw = W - (bx - x) - (L.narrow ? 10 : 60)
    const cpuY = y + L.stH - 26
    const memY = y + L.stH - 13
    c.font = `500 9.5px ${SANS}`
    c.textAlign = "left"
    c.fillStyle = tk.mutedFg
    c.fillText("CPU", x + 10, cpuY + 5)
    c.fillText("MEM", x + 10, memY + 5)
    meter(c, tk, bx, cpuY, bw, v.cpu, col)
    meter(c, tk, bx, memY, bw, mf, mf > 0.9 ? tk.destructive : mf > 0.75 ? tk.warning : tk.mutedFg)
    if (!L.narrow) {
      c.font = `500 10.5px ${MONO}`
      c.textAlign = "right"
      c.fillStyle = tk.fg
      c.fillText(`${Math.round(v.cpu * p.vcpu * 1000)}m`, x + W - 10, cpuY + 5.5)
      c.fillText(`${Math.round(v.mem)}Mi`, x + W - 10, memY + 5.5)
    }
    c.restore()
  }

  /* ---------- error marks by the queue ---------- */
  for (const ev of ctl.events) {
    if (ev.slot < 0 || ev.shownAt === undefined) continue
    const t = L.tunnels.get(ev.slot)
    if (!t) continue
    const q = (now - ev.shownAt) / 700
    if (q > 1) continue
    c.save()
    c.globalAlpha = 1 - q
    c.strokeStyle = tk.destructive
    c.lineWidth = 2
    xMark(c, L.qX - 12, t.y - qh / 2 - 6 - q * 6, 3.5)
    c.restore()
  }

  /* ---------- requests ---------- */
  const many = ctl.dotsOut.length > 260
  const rIn = L.narrow ? 3 : 3.6
  const rOut = L.narrow ? 3.2 : 4.2
  const trunkD = delay * 0.55
  const trunkLen = tx1 - tx0
  let w = 0
  for (const r of ctl.dotsIn) {
    if (r.dead || r.tArr < sim.t) continue
    ctl.dotsIn[w++] = r
    const u = 1 - (r.tArr - sim.t) / trunkD
    if (u < 0) continue
    const lane = (((r.id * 2654435761) >>> 0) / 4294967296) * 2 - 1
    const off = lane * (L.tube / 2 - rIn - 1.5) * Math.min(1, u * 5, (1 - u) * 5)
    bead(c, tx0 + trunkLen * u, L.cy + off, rIn, tk.mutedFg, !many)
  }
  ctl.dotsIn.length = w
  w = 0
  for (const dot of ctl.dotsOut) {
    const t = L.tunnels.get(dot.slot)
    const u = (sim.t - dot.t0) / delay
    if (!t || u > 1) continue
    ctl.dotsOut[w++] = dot
    if (u < 0) continue
    const [px, py, nx, ny] = pointAt(t, u * t.len)
    const off = dot.lane * (L.tube / 2 - rOut - 1.5) * Math.min(1, u * 6, (1 - u) * 5)
    bead(c, px + nx * off, py + ny * off, rOut, tk.pod[dot.slot], !many)
  }
  ctl.dotsOut.length = w

  /* ---------- balancer ---------- */
  w = 0
  for (const t0 of ctl.pulses) {
    const q = (now - t0) / 650
    if (q > 1) continue
    ctl.pulses[w++] = t0
    c.strokeStyle = alpha(tk.primary, 0.22 * (1 - q))
    c.lineWidth = 1.5
    c.beginPath()
    c.arc(L.lbX, L.cy, L.lbR + 2 + q * 14, 0, TAU)
    c.stroke()
  }
  ctl.pulses.length = w
  if (now - lbFlash < 700) {
    const q = (now - lbFlash) / 700
    c.strokeStyle = alpha(tk.destructive, 0.6 * (1 - q))
    c.lineWidth = 2
    c.beginPath()
    c.arc(L.lbX, L.cy, L.lbR + 4 + q * 10, 0, TAU)
    c.stroke()
  }
  c.fillStyle = tk.primary
  c.beginPath()
  c.arc(L.lbX, L.cy, L.lbR, 0, TAU)
  c.fill()
  c.fillStyle = tk.primaryFg
  c.font = `600 ${L.narrow ? 11 : 12}px ${SANS}`
  c.textAlign = "center"
  c.textBaseline = "middle"
  c.fillText("LB", L.lbX, L.cy + 0.5)
  c.textBaseline = "alphabetic"
  c.font = `500 11px ${SANS}`
  c.fillStyle = tk.mutedFg
  c.fillText(BALANCER_BY_ID[sim.alg]?.short ?? sim.alg, L.lbX, L.cy + L.lbR + 18)
}

