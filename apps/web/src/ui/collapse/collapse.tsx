import { type ReactNode, useState } from "react"

import { cn } from "@/lib/utils"

/**
 * Content that opens and closes by sliding its height: the one row of a grid going from 0fr to
 * 1fr, so what sits under it moves with it instead of jumping, both ways.
 *
 * The content mounts the first time it opens and then stays mounted, so opening it again renders
 * nothing new. Closed, it is inert and invisible: out of the tab order, the accessibility tree and
 * find in page. It clips its content only while it moves or is closed, so a focus ring at its edge
 * shows once it is open.
 *
 * `appear` makes one that mounts already open grow into place, for content that turns up on its
 * own, such as a result or a hint. `gap` is the gap of the flex column it sits in: it takes that
 * space into its own height, so the gap opens with it rather than at once.
 */
export function Collapse({
  open,
  appear = false,
  gap,
  id,
  className,
  children,
}: {
  open: boolean
  appear?: boolean
  gap?: string
  id?: string
  className?: string
  children: ReactNode
}) {
  const [seen, setSeen] = useState(open)
  if (open && !seen) setSeen(true)
  return (
    <div
      id={id}
      data-slot="collapse"
      data-state={open ? "open" : "closed"}
      inert={!open}
      style={gap ? { marginTop: `calc(-1 * ${gap})` } : undefined}
      className={cn(
        "grid grid-cols-1 transition-[grid-template-rows,visibility] duration-200 ease-out motion-reduce:transition-none",
        open ? "grid-rows-[1fr]" : "invisible grid-rows-[0fr]",
        open && appear && "animate-collapse-appear motion-reduce:animate-none",
        className,
      )}
    >
      <div className={cn("min-h-0 min-w-0", open ? "animate-collapse-clip motion-reduce:animate-none" : "overflow-hidden")}>
        {seen && (gap ? <div style={{ paddingTop: gap }}>{children}</div> : children)}
      </div>
    </div>
  )
}
