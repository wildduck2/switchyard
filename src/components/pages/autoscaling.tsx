import { CalculatorIcon } from "lucide-react"
import { useEffect, useState } from "react"

import { AutoscaleChart } from "@/components/charts"
import { Field, Hint, Row, Stepper } from "@/components/common"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Card, CardAction, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Label } from "@/components/ui/label"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { Separator } from "@/components/ui/separator"
import { Slider } from "@/components/ui/slider"
import { Switch } from "@/components/ui/switch"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table"
import { cn } from "@/lib/utils"
import { MAXPODS } from "@/sim/constants"
import { controller, useSimSnapshot } from "@/sim/controller"
import { fmtMs } from "@/sim/format"
import { WORKLOADS } from "@/sim/workloads"

function HpaCard() {
  const snap = useSimSnapshot()
  const h = snap.hpa
  const [target, setTarget] = useState(Math.round(h.target * 100))
  useEffect(() => setTarget(Math.round(h.target * 100)), [h.target])
  return (
    <Card>
      <CardHeader>
        <CardTitle>Horizontal Pod Autoscaler</CardTitle>
        <CardDescription>Adds or removes pods to keep average CPU near a target.</CardDescription>
        <CardAction>
          <Switch checked={h.enabled} onCheckedChange={(v) => controller.setHpa({ enabled: v })} aria-label="Enable HPA" />
        </CardAction>
      </CardHeader>
      <CardContent className="flex flex-col gap-5">
        {h.enabled ? (
          <>
            <Field label="Target CPU" htmlFor="hpa-target" value={`${target}%`} hint="Lower targets leave more headroom for spikes and cost more.">
              <Slider
                id="hpa-target"
                min={30}
                max={90}
                step={5}
                value={[target]}
                onValueChange={([v]) => {
                  setTarget(v)
                  controller.setHpa({ target: v / 100 })
                }}
              />
            </Field>
            <div className="grid grid-cols-2 gap-4">
              <div className="flex flex-col gap-2">
                <Label>Min pods</Label>
                <Stepper label="min pods" value={h.min} min={1} max={h.max} onChange={(v) => controller.setHpa({ min: v })} />
              </div>
              <div className="flex flex-col gap-2">
                <Label>Max pods</Label>
                <Stepper label="max pods" value={h.max} min={h.min} max={MAXPODS} onChange={(v) => controller.setHpa({ max: v })} />
              </div>
            </div>
            <div className="flex items-center justify-between gap-3">
              <Label htmlFor="predictive" className="flex-col items-start gap-1">
                Predictive scaling
                <span className="text-xs font-normal text-muted-foreground">Also scale for the forecast 10 s ahead, so pods are ready before the traffic arrives.</span>
              </Label>
              <Switch id="predictive" checked={h.predictive} onCheckedChange={(v) => controller.setHpa({ predictive: v })} />
            </div>
            <Separator />
            <div className="flex flex-col">
              <Row label="Average CPU">
                <span className={cn(snap.hpaInfo.util > h.target * 1.1 && "text-warning")}>{Math.round(snap.hpaInfo.util * 100)}%</span>
              </Row>
              <Row label="Needed for CPU">{snap.hpaInfo.reactive || "–"} pods</Row>
              {h.predictive && <Row label="Needed for forecast">{snap.hpaInfo.predictive || "–"} pods</Row>}
              <Row label="Desired">
                {snap.desired} pods <span className="text-muted-foreground">({snap.ready} ready)</span>
              </Row>
            </div>
          </>
        ) : (
          <>
            <div className="flex items-center justify-between gap-3">
              <Label>Replicas</Label>
              <Stepper label="replicas" value={snap.replicas} min={1} max={MAXPODS} onChange={(v) => controller.setReplicas(v)} />
            </div>
            <Hint>The HPA is off, so the deployment keeps a fixed number of pods. Turn it on to scale with load.</Hint>
          </>
        )}
      </CardContent>
    </Card>
  )
}

function ForecastCard() {
  const snap = useSimSnapshot()
  return (
    <Card className="lg:col-span-2">
      <CardHeader>
        <CardTitle>Traffic, forecast and capacity</CardTitle>
        <CardDescription>
          Last 2 minutes and a 30 s forecast{snap.forecastNext !== null ? `: about ${Math.round(snap.forecastNext)} req/s in 10 s` : ""}.
        </CardDescription>
        <CardAction className="hidden flex-wrap items-center justify-end gap-x-4 gap-y-1 text-xs text-muted-foreground sm:flex">
          <span className="inline-flex items-center gap-1.5">
            <span className="h-0.5 w-3 rounded bg-primary" />
            Requests
          </span>
          <span className="inline-flex items-center gap-1.5">
            <span className="h-2 w-3 rounded-sm bg-[var(--pod-1)]/30" />
            Forecast
          </span>
          <span className="inline-flex items-center gap-1.5">
            <span className="w-3 border-t-2 border-dashed border-success" />
            Capacity
          </span>
          <span className="inline-flex items-center gap-1.5">
            <span className="h-2.5 w-1.5 rounded-[2px] bg-[var(--pod-2)]/60" />
            Ready pods
          </span>
        </CardAction>
      </CardHeader>
      <CardContent className="px-3">
        <AutoscaleChart height={320} />
      </CardContent>
    </Card>
  )
}

function PlannerCard() {
  const snap = useSimSnapshot()
  const wl = WORKLOADS[snap.wl]
  const [rps, setRps] = useState(() => Math.min(wl.max, Math.round(snap.rps * 1.5)))
  const [slo, setSlo] = useState(150)
  const plan = snap.plan
  const best = plan.rows.find((r) => r.pods === plan.best)
  return (
    <Card className="pb-2">
      <CardHeader>
        <CardTitle>Capacity planner</CardTitle>
        <CardDescription>Simulates a steady load against 1, 2, 3… pods of the current template and finds the smallest count that meets the latency goal.</CardDescription>
      </CardHeader>
      <CardContent className="grid gap-5 md:grid-cols-[1fr_180px_auto] md:items-end">
        <Field label="Expected peak" htmlFor="plan-rps" value={`${rps} req/s`}>
          <Slider id="plan-rps" min={10} max={wl.max} step={wl.max > 300 ? 10 : 1} value={[rps]} onValueChange={([v]) => setRps(v)} />
        </Field>
        <div className="flex flex-col gap-2.5">
          <Label htmlFor="plan-slo">p99 goal</Label>
          <Select value={String(slo)} onValueChange={(v) => setSlo(Number(v))}>
            <SelectTrigger id="plan-slo" className="w-full">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              {[100, 150, 250, 500, 1000].map((v) => (
                <SelectItem key={v} value={String(v)}>
                  under {v} ms
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        </div>
        <Button onClick={() => controller.planCapacity(rps, slo)} disabled={plan.busy}>
          <CalculatorIcon />
          {plan.busy ? "Simulating…" : "Plan capacity"}
        </Button>
      </CardContent>
      {(plan.rows.length > 0 || plan.busy) && (
        <>
          {best && (
            <div className="mx-5 mt-5 rounded-lg border border-success/30 bg-success/5 px-4 py-3 text-sm animate-in fade-in-0">
              For {plan.rps} req/s under {plan.sloMs} ms, run <span className="font-semibold">{best.pods} pods</span> on {best.nodes} nodes, about{" "}
              <span className="font-semibold">${best.cost.toFixed(2)}/h</span> (${(best.cost * 730).toFixed(0)}/month). p99 would be {Math.round(best.p99)} ms at{" "}
              {Math.round(best.cpu * 100)}% CPU.
            </div>
          )}
          {!plan.busy && plan.best === null && plan.rows.length > 0 && (
            <div className="mx-5 mt-5 rounded-lg border border-destructive/30 bg-destructive/5 px-4 py-3 text-sm">
              Even {plan.rows[plan.rows.length - 1].pods} pods miss the goal. Try bigger pods, a higher goal, or a lighter workload.
            </div>
          )}
          <Table className="mt-3 min-w-[600px]">
            <TableHeader>
              <TableRow className="hover:bg-transparent">
                <TableHead>Pods</TableHead>
                <TableHead className="text-right">p99</TableHead>
                <TableHead className="text-right">Errors</TableHead>
                <TableHead className="text-right">Avg CPU</TableHead>
                <TableHead className="text-right">Nodes</TableHead>
                <TableHead className="text-right">Cost / hour</TableHead>
                <TableHead />
              </TableRow>
            </TableHeader>
            <TableBody>
              {plan.rows.map((r) => {
                const [v, u] = fmtMs(r.p99)
                return (
                  <TableRow key={r.pods} className={cn("animate-in fade-in-0 duration-300", r.pods === plan.best && "bg-success/5")}>
                    <TableCell className="font-medium">{r.pods}</TableCell>
                    <TableCell className={cn("text-right", !r.meets && "text-muted-foreground")}>
                      {v} {u}
                    </TableCell>
                    <TableCell className={cn("text-right", r.err > 0.005 && "text-destructive")}>{(r.err * 100).toFixed(1)}%</TableCell>
                    <TableCell className="text-right">{Math.round(r.cpu * 100)}%</TableCell>
                    <TableCell className="text-right">{r.nodes}</TableCell>
                    <TableCell className="text-right">${r.cost.toFixed(2)}</TableCell>
                    <TableCell className="text-right">
                      {r.pods === plan.best ? (
                        <Badge variant="outline" className="text-success">
                          Recommended
                        </Badge>
                      ) : r.meets ? (
                        <span className="text-xs text-muted-foreground">meets goal</span>
                      ) : null}
                    </TableCell>
                  </TableRow>
                )
              })}
              {plan.busy && (
                <TableRow>
                  <TableCell colSpan={7} className="text-muted-foreground">
                    <span className="inline-flex items-center gap-2">
                      <span className="size-2 animate-pulse rounded-full bg-warning" />
                      Simulating {plan.rows.length + 1} pods…
                    </span>
                  </TableCell>
                </TableRow>
              )}
            </TableBody>
          </Table>
        </>
      )}
    </Card>
  )
}

export function AutoscalingPage() {
  return (
    <div className="flex flex-col gap-4">
      <div className="grid gap-4 lg:grid-cols-3">
        <HpaCard />
        <ForecastCard />
      </div>
      <PlannerCard />
    </div>
  )
}
