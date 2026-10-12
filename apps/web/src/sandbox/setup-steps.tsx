import { CheckIcon, CircleCheckIcon, CircleDashedIcon, CircleXIcon, LoaderCircleIcon, XIcon } from "lucide-react"
import type { ReactNode } from "react"

import { cn } from "@/lib/utils"
import { Collapse } from "@/ui/collapse"
import type { SetupStep } from "@switchyard/kit/protocol"
import { type StepState, stepTime } from "./setup"

/** a step's state in words, for a screen reader: the icon and the colour say it to everyone else */
const SAY: Record<StepState, string> = { waiting: "not started", active: "in progress", done: "done", failed: "failed" }

/**
 * One numbered step of the sandbox page, in the style of duck-ui's docs steps: a number on a line
 * down the side, the list being `<ol className="ms-4 border-s">`. What the step asks for shows
 * while it is the one to do, or has failed; a done step folds to its title and a line saying what
 * it found. Both slide, so nothing under them jumps.
 */
export function SetupItem({ n, state, title, summary, children }: { n: number; state: StepState; title: string; summary: ReactNode; children: ReactNode }) {
  return (
    <li className="relative ps-8 pb-8 last:pb-0">
      <span
        aria-hidden
        className={cn(
          "absolute -start-[18px] -top-1 flex size-9 items-center justify-center rounded-full border-4 border-background font-mono text-sm font-medium transition-colors",
          state === "waiting" && "bg-muted text-muted-foreground",
          state === "active" && "bg-foreground text-background",
          state === "done" && "bg-success text-background",
          state === "failed" && "bg-destructive text-background",
        )}
      >
        {state === "done" ? <CheckIcon className="size-4" /> : state === "failed" ? <XIcon className="size-4" /> : n}
      </span>
      <h3 className={cn("flex min-h-7 items-center text-base font-semibold", state === "waiting" && "text-muted-foreground")}>
        {title}
        <span className="sr-only">{`, ${SAY[state]}`}</span>
      </h3>
      <Collapse open={state === "done"}>
        <p className="text-sm text-muted-foreground">{summary}</p>
      </Collapse>
      <Collapse open={state === "active" || state === "failed"}>
        <div className="flex flex-col gap-3 pt-3">{children}</div>
      </Collapse>
    </li>
  )
}

/** a start's stages in order, each with how long it took or has taken so far */
export function SetupStages({ steps, now, className }: { steps: SetupStep[]; now: number; className?: string }) {
  return (
    <ol className={cn("flex flex-col gap-1.5 text-sm", className)}>
      {steps.map((s) => (
        <li key={s.id} className="flex items-center gap-2.5">
          {s.state === "active" ? (
            <LoaderCircleIcon className="size-4 shrink-0 animate-spin text-muted-foreground" />
          ) : s.state === "done" ? (
            <CircleCheckIcon className="size-4 shrink-0 text-success" />
          ) : s.state === "failed" ? (
            <CircleXIcon className="size-4 shrink-0 text-destructive" />
          ) : (
            <CircleDashedIcon className="size-4 shrink-0 text-muted-foreground/50" />
          )}
          <span className={cn("min-w-0 flex-1 truncate", s.state === "waiting" && "text-muted-foreground")}>
            {s.label}
            <span className="sr-only">{`, ${SAY[s.state]}`}</span>
          </span>
          <span className="font-mono text-xs tabular-nums text-muted-foreground">{stepTime(s, now)}</span>
        </li>
      ))}
    </ol>
  )
}
