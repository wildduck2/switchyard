import { ArrowRightIcon, DatabaseIcon, GaugeIcon, RocketIcon } from "lucide-react"
import type { ReactNode } from "react"

import { Row } from "@/components/common"
import { EventsFeed } from "@/components/events-feed"
import { KpiRow } from "@/components/kpi-row"
import { LatencyCard } from "@/components/latency-card"
import type { PageId } from "@/components/layout/pages"
import { TrafficCard } from "@/components/traffic-card"
import { Badge } from "@/components/ui/badge"
import { Card, CardAction, CardContent, CardHeader, CardTitle } from "@/components/ui/card"
import { Progress } from "@/components/ui/progress"
import { RELEASES } from "@/sim/catalog"
import { useSimSnapshot } from "@/sim/controller"
import { fmtMs } from "@/sim/format"

function SummaryCard({
  title,
  icon,
  go,
  to,
  children,
}: {
  title: string
  icon: ReactNode
  go: (p: PageId) => void
  to: PageId
  children: ReactNode
}) {
  return (
    <Card className="gap-3" style={{ animationDelay: "220ms" }}>
      <CardHeader>
        <CardTitle className="flex items-center gap-2 text-sm">
          <span className="text-muted-foreground [&_svg]:size-4">{icon}</span>
          {title}
        </CardTitle>
        <CardAction>
          <button type="button" onClick={() => go(to)} className="inline-flex items-center gap-1 text-xs text-muted-foreground hover:text-foreground">
            Open <ArrowRightIcon className="size-3" />
          </button>
        </CardAction>
      </CardHeader>
      <CardContent className="flex flex-col">{children}</CardContent>
    </Card>
  )
}

export function OverviewPage({ go }: { go: (p: PageId) => void }) {
  const snap = useSimSnapshot()
  const ro = snap.rollout && (snap.rollout.state === "progressing" || snap.rollout.state === "analyzing" || snap.rollout.state === "paused") ? snap.rollout : null
  const [dbp, dbu] = fmtMs(snap.db.p99)
  return (
    <div className="flex flex-col gap-4">
      <KpiRow />
      <div className="grid gap-4 xl:grid-cols-[minmax(0,1fr)_340px]">
        <TrafficCard />
        <EventsFeed className="max-h-[720px] xl:max-h-none" />
      </div>
      <div className="grid gap-4 lg:grid-cols-3">
        <SummaryCard title="Deployment" icon={<RocketIcon />} go={go} to="deployments">
          <Row label="Current">
            {snap.current.id} <span className="text-muted-foreground">rev {snap.current.revision}</span>
          </Row>
          {ro ? (
            <div className="mt-1 flex flex-col gap-2">
              <div className="flex items-center justify-between text-sm">
                <span>
                  {ro.from} → {ro.to}
                </span>
                <Badge variant="outline" className="capitalize">
                  {ro.state}
                </Badge>
              </div>
              <Progress value={ro.progress * 100} />
              <p className="text-xs text-muted-foreground">{ro.step}</p>
            </div>
          ) : (
            <Row label="Last rollout">{snap.history[0] ? `${snap.history[0].to}, ${snap.history[0].state === "rolledback" ? "rolled back" : snap.history[0].state}` : "none yet"}</Row>
          )}
          <Row label="Release">{RELEASES[snap.current.quality].label}</Row>
        </SummaryCard>
        <SummaryCard title="Autoscaling" icon={<GaugeIcon />} go={go} to="autoscaling">
          <Row label="Replicas">
            {snap.ready} ready of {snap.desired}
          </Row>
          <Row label="HPA">{snap.hpa.enabled ? `on, target ${Math.round(snap.hpa.target * 100)}% CPU${snap.hpa.predictive ? ", predictive" : ""}` : "off"}</Row>
          <Row label="Forecast in 10 s">{snap.forecastNext !== null ? `${Math.round(snap.forecastNext)} req/s` : "gathering data"}</Row>
        </SummaryCard>
        <SummaryCard title="Database" icon={<DatabaseIcon />} go={go} to="resilience">
          <Row label="Connections">
            {snap.db.active} of {snap.db.pool}
            {snap.db.waiting ? <span className="text-destructive"> · {snap.db.waiting} waiting</span> : null}
          </Row>
          <Row label="Query p99">
            {dbp} {dbu}
          </Row>
          <Row label="Migration">{snap.migration ? `${snap.migration.id} ${Math.round(snap.migration.progress * 100)}%` : "none running"}</Row>
        </SummaryCard>
      </div>
      <LatencyCard />
    </div>
  )
}
