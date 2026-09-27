import { CheckCircle2Icon, CircleDashedIcon, CircleXIcon, EyeIcon, type LucideIcon } from "lucide-react"
import type { ReactNode } from "react"

import { cn } from "@/lib/utils"
import { Badge } from "@/ui/badge"
import type { ItemState } from "@/progress/store"

export type ItemStatus = "todo" | "passed" | "failed" | "skipped"

export function statusOf(s: ItemState | undefined, failedNow = false): ItemStatus {
  if (s?.ok) return "passed"
  if (s?.skipped) return "skipped"
  if (failedNow || (s && s.tries > 0)) return "failed"
  return "todo"
}

export function StatusBadge({ status, assisted, self }: { status: ItemStatus; assisted?: boolean; self?: boolean }) {
  if (status === "passed")
    return (
      <Badge variant="outline" size="sm" className="gap-1 border-success/30 bg-success/10 text-success">
        <CheckCircle2Icon className="size-3" />
        {self ? "Done" : assisted ? "Passed with help" : "Passed"}
      </Badge>
    )
  if (status === "failed")
    return (
      <Badge variant="outline" size="sm" className="gap-1 border-destructive/30 bg-destructive/10 text-destructive">
        <CircleXIcon className="size-3" />
        Not yet
      </Badge>
    )
  if (status === "skipped")
    return (
      <Badge variant="outline" size="sm" className="gap-1 text-muted-foreground">
        <EyeIcon className="size-3" />
        Skipped
      </Badge>
    )
  return (
    <Badge variant="outline" size="sm" className="gap-1 text-muted-foreground">
      <CircleDashedIcon className="size-3" />
      To do
    </Badge>
  )
}

/** the card every interactive item sits in */
export function ItemFrame({
  icon: Icon,
  kind,
  title,
  status,
  assisted,
  self,
  optional,
  node,
  children,
  className,
  id,
}: {
  icon: LucideIcon
  kind: string
  title?: ReactNode
  status: ItemStatus
  assisted?: boolean
  /** checked off by the learner, not by the sandbox */
  self?: boolean
  optional?: boolean
  /** the sandbox node the item works on */
  node?: number
  children: ReactNode
  className?: string
  id?: string
}) {
  return (
    <section
      id={id}
      className={cn(
        "not-prose my-6 scroll-mt-20 overflow-hidden rounded-xl border bg-card shadow-xs transition-colors duration-300",
        status === "passed" && "border-success/30",
        className,
      )}
    >
      <header className="flex items-center gap-2 border-b bg-muted/30 px-4 py-2.5">
        <Icon className="size-4 text-muted-foreground" />
        <span className="text-xs font-semibold tracking-wide text-muted-foreground uppercase">{kind}</span>
        {optional && (
          <Badge variant="outline" size="sm" className="text-muted-foreground">
            Optional
          </Badge>
        )}
        {node && <span className="font-mono text-xs text-muted-foreground">node{node}</span>}
        <span className="ms-auto">
          <StatusBadge status={status} assisted={assisted} self={self} />
        </span>
      </header>
      <div className="flex flex-col gap-4 p-4">
        {title && <h3 className="text-base font-semibold">{title}</h3>}
        {children}
      </div>
    </section>
  )
}

export function Feedback({ ok, children }: { ok: boolean; children: ReactNode }) {
  return (
    <div
      className={cn(
        "animate-in fade-in-0 slide-in-from-top-1 rounded-lg border px-3 py-2.5 text-sm duration-300",
        ok ? "border-success/30 bg-success/5" : "border-destructive/30 bg-destructive/5",
      )}
      role="status"
    >
      {children}
    </div>
  )
}
