import { useRef } from "react"

import { DPR } from "@/lib/canvas"
import { controller, useFrame } from "@/sim/controller"
import { drawMap, type PodVis } from "./draw"
import { computeLayout, type MapLayout } from "./layout"

export function TrafficMap() {
  const ref = useRef<HTMLCanvasElement>(null)
  const layout = useRef<{ key: string; L: MapLayout } | null>(null)
  const vis = useRef(new Map<number, PodVis>())

  useFrame((now, dt) => {
    const el = ref.current
    if (!el) return
    const W = el.clientWidth
    if (!W) return
    const slots = controller.sim.pods.map((p) => p.slot)
    const key = `${W}:${slots.join(",")}`
    if (layout.current?.key !== key) {
      const L = computeLayout(W, slots)
      const d = DPR()
      el.width = Math.round(W * d)
      el.height = Math.round(L.H * d)
      el.style.height = `${L.H}px`
      layout.current = { key, L }
    }
    const c = el.getContext("2d")
    if (c) drawMap(c, layout.current.L, controller, vis.current, now, dt)
  })

  return (
    <canvas
      ref={ref}
      className="block w-full"
      role="img"
      aria-label="Requests travel from clients through the load balancer to each pod's queue. Pods show busy workers, CPU and memory."
    />
  )
}
