import { TrafficMap } from "@/components/traffic-map/traffic-map"
import { Card, CardAction, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Tabs, TabsList, TabsTrigger } from "@/components/ui/tabs"
import { controller, useSimSnapshot } from "@/sim/controller"
import { SCENARIO_BY_ID, SCENARIOS } from "@/sim/scenarios"
import type { ScenarioId } from "@/sim/types"

function Legend() {
  return (
    <div className="flex flex-wrap gap-x-5 gap-y-1.5 px-5 text-xs text-muted-foreground">
      <span className="inline-flex items-center gap-2">
        <span className="size-2 rounded-full bg-[var(--pod-1)] shadow-[0_0_0_3px_color-mix(in_srgb,var(--pod-1)_20%,transparent)]" />
        Request on the way
      </span>
      <span className="inline-flex items-center gap-2">
        <span className="inline-flex h-3 items-center gap-0.5 rounded-full border px-1">
          {[0, 1, 2].map((i) => (
            <span key={i} className="size-1.5 rounded-full bg-[var(--pod-1)]" />
          ))}
        </span>
        Waiting in the pod's queue
      </span>
      <span className="inline-flex items-center gap-2">
        <span className="inline-flex gap-0.5">
          <span className="h-2.5 w-1.5 rounded-[2px] bg-[var(--pod-1)]" />
          <span className="h-2.5 w-1.5 rounded-[2px] bg-muted" />
        </span>
        Busy worker
      </span>
      <span className="inline-flex items-center gap-2">
        <span className="w-4 border-t-2 border-dashed border-muted-foreground" />
        Out of the pool
      </span>
      <span className="inline-flex items-center gap-2">
        <span className="text-sm leading-none font-semibold text-destructive">×</span>
        Rejected or failed
      </span>
    </div>
  )
}

export function TrafficCard() {
  const snap = useSimSnapshot()
  return (
    <Card style={{ animationDelay: "140ms" }}>
      <CardHeader className="gap-2">
        <CardTitle>Traffic</CardTitle>
        <CardDescription key={snap.scenario} className="max-w-[70ch] animate-in fade-in-0 duration-300">
          {SCENARIO_BY_ID[snap.scenario].note}
        </CardDescription>
        <CardAction>
          <Tabs value={snap.scenario} onValueChange={(v) => controller.applyScenario(v as ScenarioId)}>
            <TabsList aria-label="Scenario" className="h-auto">
              {SCENARIOS.map((s) => (
                <TabsTrigger key={s.id} value={s.id}>
                  {s.label}
                </TabsTrigger>
              ))}
            </TabsList>
          </Tabs>
        </CardAction>
      </CardHeader>
      <CardContent className="px-3">
        <TrafficMap />
      </CardContent>
      <Legend />
    </Card>
  )
}
