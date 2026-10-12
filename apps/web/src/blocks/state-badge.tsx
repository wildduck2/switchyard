import type { SandboxPhase } from "@switchyard/kit/protocol"
import { LoaderIcon } from "lucide-react"
import type { ReactNode } from "react"

import { cn } from "@/lib/utils"
import { StatusDot, type Tone } from "@/sandbox/sandbox-status"
import { Badge } from "@/ui/badge"

const TONES: Record<Tone, string> = {
  ok: "border-success/30 bg-success/10 text-emerald-700 dark:text-emerald-400",
  busy: "border-warning/40 bg-warning/15 text-amber-700 dark:text-amber-300",
  off: "border-border bg-muted text-muted-foreground",
  bad: "border-destructive/30 bg-destructive/10 text-destructive",
}

/** a state in a word or two, in its tone's colour: a spinner while it moves, a dot once it holds */
export function StateBadge({ tone, children, className }: { tone: Tone; children: ReactNode; className?: string }) {
  return (
    <Badge variant="outline" size="sm" className={cn("gap-1.5 rounded-full", TONES[tone], className)}>
      <StateIcon tone={tone} />
      {children}
    </Badge>
  )
}

/** a failure: the word in a badge, and its reason beside it, too long for one */
export function FailedState({ reason }: { reason: string }) {
  return (
    <>
      <StateBadge tone="bad">Failed</StateBadge>
      <span className="text-destructive">{reason}</span>
    </>
  )
}

/** the badge's icon alone, for where a word does not fit */
export function StateIcon({ tone, className }: { tone: Tone; className?: string }) {
  return tone === "busy" ? (
    <LoaderIcon aria-hidden className={cn("size-3 animate-spin text-amber-600 dark:text-amber-300", className)} />
  ) : (
    <StatusDot tone={tone} className={className} />
  )
}

export const phaseTone = (phase: SandboxPhase): Tone => (phase === "ready" ? "ok" : phase === "error" ? "bad" : phase === "stopped" ? "off" : "busy")
