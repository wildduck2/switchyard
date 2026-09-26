import * as React from "react"

import { cn } from "@/lib/utils"

type Tone = "default" | "warning" | "destructive" | "muted"

const toneClass: Record<Tone, string> = {
  default: "bg-primary",
  warning: "bg-warning",
  destructive: "bg-destructive",
  muted: "bg-primary/30",
}

/** shadcn-style progress bar. `value` is 0..100. */
function Progress({
  className,
  value = 0,
  tone = "default",
  ...props
}: React.ComponentProps<"div"> & { value?: number; tone?: Tone }) {
  return (
    <div
      data-slot="progress"
      role="progressbar"
      aria-valuemin={0}
      aria-valuemax={100}
      aria-valuenow={Math.round(value)}
      className={cn("relative h-1.5 w-full overflow-hidden rounded-full bg-primary/10", className)}
      {...props}
    >
      <div
        data-slot="progress-indicator"
        className={cn(
          "h-full rounded-full transition-[width,background-color] duration-500 ease-out",
          toneClass[tone],
        )}
        style={{ width: `${Math.max(0, Math.min(100, value))}%` }}
      />
    </div>
  )
}

export { Progress }
