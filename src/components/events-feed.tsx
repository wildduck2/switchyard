import { CircleAlertIcon, CircleCheckIcon, InfoIcon, TriangleAlertIcon } from "lucide-react"

import { clock } from "@/components/common"
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { cn } from "@/lib/utils"
import { useSimSnapshot } from "@/sim/controller"
import type { EventLevel } from "@/sim/types"

const ICON: Record<EventLevel, { icon: typeof InfoIcon; cls: string }> = {
  info: { icon: InfoIcon, cls: "text-muted-foreground" },
  success: { icon: CircleCheckIcon, cls: "text-success" },
  warning: { icon: TriangleAlertIcon, cls: "text-warning" },
  error: { icon: CircleAlertIcon, cls: "text-destructive" },
}

export function EventsFeed({ limit = 40, className }: { limit?: number; className?: string }) {
  const snap = useSimSnapshot()
  const items = snap.events.slice(-limit).reverse()
  return (
    <Card className={cn("gap-3 pb-0", className)} style={{ animationDelay: "160ms" }}>
      <CardHeader>
        <CardTitle>Events</CardTitle>
        <CardDescription>What the cluster just did.</CardDescription>
      </CardHeader>
      <CardContent className="min-h-0 flex-1 overflow-y-auto px-0 pb-3">
        <ol className="flex flex-col">
          {items.map((e, i) => {
            const I = ICON[e.level]
            return (
              <li
                key={`${e.t}-${e.msg}`}
                className={cn("flex gap-3 border-b px-5 py-2.5 last:border-0", i === 0 && "animate-in fade-in-0 slide-in-from-top-1 duration-300")}
              >
                <I.icon className={cn("mt-0.5 size-4 shrink-0", I.cls)} />
                <div className="min-w-0 flex-1">
                  <p className="text-[13px] leading-snug text-pretty">{e.msg}</p>
                </div>
                <time className="shrink-0 font-mono text-[11px] text-muted-foreground tabular-nums">{clock(e.t)}</time>
              </li>
            )
          })}
          {items.length === 0 && <li className="px-5 py-2.5 text-sm text-muted-foreground">Nothing yet.</li>}
        </ol>
      </CardContent>
    </Card>
  )
}
