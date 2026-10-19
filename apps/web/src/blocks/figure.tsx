import type { FigureAsset } from "@switchyard/kit/types"
import { Maximize2Icon, XIcon } from "lucide-react"
import { useState } from "react"

import { Dialog, DialogClose, DialogContent, DialogDescription, DialogTitle } from "@/ui/dialog"

const corner =
  "grid size-7 place-items-center rounded-md text-muted-foreground transition hover:bg-muted hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"

function Images({ figure, large = false }: { figure: FigureAsset; large?: boolean }) {
  return (
    <div className="lesson-figure-images" style={{ maxWidth: figure.width, minWidth: large ? figure.width : undefined }}>
      {(["light", "dark"] as const).map((theme) => (
        <img
          key={theme}
          data-figure-theme={theme}
          src={figure[theme]}
          width={figure.width}
          height={figure.height}
          alt={figure.alt}
          loading={large ? "eager" : "lazy"}
          decoding="async"
        />
      ))}
    </div>
  )
}

/** A prebuilt scene: the lesson page only downloads SVG images, never an editor or renderer. */
export function LessonFigure({ figure, caption }: { figure: FigureAsset; caption?: string }) {
  const [open, setOpen] = useState(false)
  return (
    <>
      <figure className="lesson-figure not-prose group/figure my-7">
        <div className="relative rounded-xl border bg-card px-3 py-4 sm:px-5">
          <button
            type="button"
            onClick={() => setOpen(true)}
            aria-label={`Enlarge figure: ${figure.alt}`}
            title="Enlarge"
            className={`${corner} absolute top-2 right-2 z-10 bg-card/90 opacity-0 group-hover/figure:opacity-100 focus-visible:opacity-100 [@media(hover:none)]:opacity-100`}
          >
            <Maximize2Icon className="size-3.5" />
          </button>
          <Images figure={figure} />
        </div>
        {caption && <figcaption className="mt-2 text-center text-xs text-muted-foreground">{caption}</figcaption>}
      </figure>
      <Dialog open={open} onOpenChange={setOpen}>
        <DialogContent className="top-[4vh] max-h-[92dvh] max-w-6xl overflow-auto p-4 pt-10 sm:px-6">
          <DialogTitle className="sr-only">{caption ?? figure.alt}</DialogTitle>
          <DialogDescription className="sr-only">The figure enlarged. Scroll to explore it. Press Escape to close.</DialogDescription>
          <DialogClose aria-label="Close" className={`${corner} absolute top-2 right-2`}>
            <XIcon className="size-4" />
          </DialogClose>
          <Images figure={figure} large />
        </DialogContent>
      </Dialog>
    </>
  )
}
