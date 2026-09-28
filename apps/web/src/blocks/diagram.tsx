import { FigureContext } from "@switchyard/diagrams"
import { Maximize2Icon, XIcon } from "lucide-react"
import type { ComponentType } from "react"
import { useEffect, useState } from "react"
import { loadDiagrams } from "virtual:courses"

import { Dialog, DialogClose, DialogContent, DialogDescription, DialogTitle } from "@/ui/dialog"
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

const corner =
  "grid size-7 place-items-center rounded-md text-muted-foreground transition hover:bg-muted hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"

/** a course diagram in the text column, with a button in its corner that shows it as large as the screen allows */
export function Diagram({ course, name, caption }: { course: string; name: string; caption?: string }) {
  const reg = useDiagrams(course)
  const [open, setOpen] = useState(false)
  if (!reg) return <Skeleton className="my-7 h-56 w-full rounded-xl" />
  const D = reg[name]
  if (!D) return null
  const enlarge = (
    <button
      type="button"
      onClick={() => setOpen(true)}
      aria-label="Enlarge diagram"
      title="Enlarge"
      // shown on hover or focus where there is a pointer; always on touch screens
      className={`${corner} bg-card/80 opacity-0 group-hover/figure:opacity-100 focus-visible:opacity-100 [@media(hover:none)]:opacity-100`}
    >
      <Maximize2Icon className="size-3.5" />
    </button>
  )
  return (
    <>
      <FigureContext value={{ action: enlarge }}>
        <D caption={caption} />
      </FigureContext>
      <Dialog open={open} onOpenChange={setOpen}>
        <DialogContent className="top-[4vh] max-h-[92dvh] max-w-6xl overflow-y-auto p-4 pt-10 sm:px-6">
          <DialogTitle className="sr-only">{caption ?? "Diagram"}</DialogTitle>
          <DialogDescription className="sr-only">The diagram enlarged. Press Escape to close.</DialogDescription>
          <DialogClose aria-label="Close" className={`${corner} absolute top-2 right-2`}>
            <XIcon className="size-4" />
          </DialogClose>
          <FigureContext value={{ large: true }}>
            <D caption={caption} />
          </FigureContext>
        </DialogContent>
      </Dialog>
    </>
  )
}
