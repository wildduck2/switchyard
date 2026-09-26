import { ActivityIcon, BoxIcon, DollarSignIcon, TimerIcon, TriangleAlertIcon } from "lucide-react"

import { Sparkline } from "@/components/charts"
import { podColor, StatCard, Unit, Value } from "@/components/common"
import { useAnimatedNumber } from "@/hooks/use-animated-number"
import { cn } from "@/lib/utils"
import { useSimSnapshot } from "@/sim/controller"
import { fmtMs } from "@/sim/format"

export function KpiRow() {
  const snap = useSimSnapshot()
  const thr = useAnimatedNumber(snap.thr)
  const p99 = useAnimatedNumber(snap.p99)
  const err = useAnimatedNumber(snap.err)
  const [p99v, p99u] = fmtMs(p99)
  const live = snap.pods.filter((p) => !p.removed)
  const perM = snap.thr > 0 ? (snap.costPerHour / (snap.thr * 3600)) * 1e6 : 0

  return (
    <div className="grid grid-cols-2 gap-4 md:grid-cols-3 xl:grid-cols-5">
      <StatCard title="Throughput" icon={<ActivityIcon />}>
        <Value>
          {Math.round(thr)}
          <Unit>req/s</Unit>
        </Value>
        <Sparkline series="thr" />
      </StatCard>
      <StatCard title="p99 latency" icon={<TimerIcon />} delay={30}>
        <Value bad={p99 >= 1000}>
          {p99v}
          <Unit>{p99u}</Unit>
        </Value>
        <Sparkline series="p99" />
      </StatCard>
      <StatCard title="Error rate" icon={<TriangleAlertIcon />} delay={60}>
        <Value bad={err > 0.01}>
          {(err * 100).toFixed(err >= 0.1 ? 0 : 1)}
          <Unit>%</Unit>
        </Value>
        <Sparkline series="err" tone="destructive" floor={0.05} />
      </StatCard>
      <StatCard title="Pods ready" icon={<BoxIcon />} delay={90}>
        <Value bad={snap.ready < snap.desired}>
          {snap.ready}
          <Unit>of {snap.desired}</Unit>
        </Value>
        <div className="mt-3 flex h-2.5 gap-1">
          {live.map((p) => (
            <span
              key={p.uid}
              title={`${p.short} · ${p.state}`}
              className={cn(
                "max-w-7 flex-1 rounded-[3px] transition-colors duration-300",
                p.state === "running" && "bg-success",
                p.state === "standby" && "bg-success/40",
                (p.state === "starting" || p.state === "pending") && "animate-pulse bg-warning",
                (p.state === "oom" || p.state === "error" || p.state === "lost") && "bg-destructive",
              )}
            />
          ))}
        </div>
        <p className="mt-2 text-xs text-muted-foreground">
          {snap.restarts} restart{snap.restarts === 1 ? "" : "s"} · {snap.ooms} OOMKilled
        </p>
      </StatCard>
      <StatCard title="Cost" icon={<DollarSignIcon />} delay={120}>
        <Value>
          ${snap.costPerHour.toFixed(2)}
          <Unit>/ hour</Unit>
        </Value>
        <div className="mt-3 flex h-2.5 gap-1">
          {snap.nodes.map((n) => (
            <span
              key={n.id}
              title={`${n.name} · ${n.type}`}
              className={cn("max-w-7 flex-1 rounded-[3px]", n.ready ? "bg-primary/70" : n.provisioning ? "animate-pulse bg-warning" : "bg-destructive")}
            />
          ))}
        </div>
        <p className="mt-2 text-xs text-muted-foreground">
          {snap.nodes.length} nodes · ${perM.toFixed(2)} per 1M requests
        </p>
      </StatCard>
    </div>
  )
}

export { podColor }
