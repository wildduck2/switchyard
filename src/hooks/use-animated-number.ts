import { useRef, useState } from "react"

import { useFrame } from "@/sim/controller"

/** eases a number toward `target` every frame so stat values glide instead of jumping */
export function useAnimatedNumber(target: number, rate = 6) {
  const [value, setValue] = useState(target)
  const cur = useRef(target)
  const tgt = useRef(target)
  tgt.current = target

  useFrame((_, dt) => {
    const t = tgt.current
    if (!Number.isFinite(t) || !Number.isFinite(cur.current)) {
      if (!Object.is(cur.current, t)) {
        cur.current = t
        setValue(t)
      }
      return
    }
    const next = cur.current + (t - cur.current) * (1 - Math.exp((-rate * dt) / 1000))
    if (Math.abs(next - cur.current) > 1e-4 * Math.max(1, Math.abs(t))) {
      cur.current = next
      setValue(next)
    }
  })

  return value
}
