import type { ComponentType } from "react"
import { useEffect, useState } from "react"
import { loadDiagrams } from "virtual:courses"

import { Skeleton } from "@/ui/skeleton"

type Registry = Record<string, ComponentType<{ caption?: string }>>
const cache = new Map<string, Registry>()

/** a course's diagram registry, loaded once per course as its own chunk */
function useDiagrams(course: string) {
  const [reg, setReg] = useState(() => cache.get(course) ?? null)
  useEffect(() => {
    const hit = cache.get(course)
    if (hit) return setReg(hit)
    let alive = true
    loadDiagrams(course).then((r) => {
      cache.set(course, r)
      if (alive) setReg(r)
    })
    return () => {
      alive = false
    }
  }, [course])
  return reg
}

export function Diagram({ course, name, caption }: { course: string; name: string; caption?: string }) {
  const reg = useDiagrams(course)
  if (!reg) return <Skeleton className="my-7 h-56 w-full rounded-xl" />
  const D = reg[name]
  return D ? <D caption={caption} /> : null
}
