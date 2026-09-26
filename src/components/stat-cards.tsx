import { ActivityIcon, BoxIcon, TimerIcon, TriangleAlertIcon } from "lucide-react"
import type { ReactNode } from "react"

import { Sparkline } from "@/components/charts"
import { Card } from "@/components/ui/card"
import { useAnimatedNumber } from "@/hooks/use-animated-number"
import { cn } from "@/lib/utils"
import { useSimSnapshot } from "@/sim/controller"
import { fmtMs } from "@/sim/format"

function StatCard({ title, icon, children, delay }: { title: string; icon: ReactNode; children: ReactNode; delay: number }) {
  return (
    <Card className="gap-0 px-5 pt-4 pb-3" style={{ animationDelay: `${delay}ms` }}>
      <div className="flex items-center justify-between text-muted-foreground">
        <span className="text-sm font-medium">{title}</span>
        <span className="[&_svg]:size-4">{icon}</span>
      </div>
      {children}
    </Card>
  )
}

function Value({ children, bad }: { children: ReactNode; bad?: boolean }) {
  return (
    <div className={cn("mt-1 text-[26px] leading-tight font-semibold tracking-tight tabular-nums transition-colors duration-300", bad && "text-destructive")}>
      {children}
    </div>
  )
}

const Unit = ({ children }: { children: ReactNode }) => <small className="ml-1 text-[13px] font-medium text-muted-foreground">{children}</small>

export function StatCards() {
  const snap = useSimSnapshot()
  const thr = useAnimatedNumber(snap.thr)
  const p99 = useAnimatedNumber(snap.p99)
  const err = useAnimatedNumber(snap.err)
  const [p99v, p99u] = fmtMs(p99)
  const live = snap.pods.filter((p) => !p.removed)

  return (
    <div className="grid grid-cols-2 gap-4 lg:grid-cols-4">
      <StatCard title="Throughput" icon={<ActivityIcon />} delay={0}>
        <Value>
          {Math.round(thr)}
          <Unit>req/s</Unit>
        </Value>
        <Sparkline series="thr" />
      </StatCard>
      <StatCard title="p99 latency" icon={<TimerIcon />} delay={40}>
        <Value bad={p99 >= 1000}>
          {p99v}
          <Unit>{p99u}</Unit>
        </Value>
        <Sparkline series="p99" />
      </StatCard>
      <StatCard title="Error rate" icon={<TriangleAlertIcon />} delay={80}>
        <Value bad={err > 0.01}>
          {(err * 100).toFixed(err >= 0.1 ? 0 : 1)}
          <Unit>%</Unit>
        </Value>
        <Sparkline series="err" tone="destructive" floor={0.05} />
      </StatCard>
      <StatCard title="Ready pods" icon={<BoxIcon />} delay={120}>
        <Value bad={snap.ready < snap.total}>
          {snap.ready}/{snap.total}
        </Value>
        <div className="mt-3 flex h-2.5 gap-1">
          {live.map((p) => (
            <span
              key={p.slot}
              className={cn(
                "max-w-7 flex-1 rounded-[3px] transition-colors duration-300",
                p.state === "running" && "bg-success",
                p.state === "starting" && "animate-pulse bg-warning",
                (p.state === "oom" || p.state === "error") && "bg-destructive",
                p.state === "terminating" && "bg-muted",
              )}
            />
          ))}
        </div>
        <p className="mt-2 text-xs text-muted-foreground">
          {snap.restarts} restart{snap.restarts === 1 ? "" : "s"} · {snap.ooms} OOMKilled
        </p>
      </StatCard>
    </div>
  )
}
