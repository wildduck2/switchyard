import { useEffect, useState } from "react"

import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { Slider } from "@/components/ui/slider"
import { controller, useSimSnapshot } from "@/sim/controller"
import type { WorkloadId } from "@/sim/types"
import { WORKLOADS } from "@/sim/workloads"

function Field({ label, htmlFor, value, hint, children }: { label: string; htmlFor: string; value?: string; hint: string; children: React.ReactNode }) {
  return (
    <div className="flex flex-col gap-2.5">
      <div className="flex items-baseline justify-between gap-2">
        <label htmlFor={htmlFor} className="text-sm font-medium">
          {label}
        </label>
        {value && <output className="text-sm font-medium tabular-nums">{value}</output>}
      </div>
      {children}
      <p className="text-xs text-muted-foreground">{hint}</p>
    </div>
  )
}

export function LoadCard() {
  const snap = useSimSnapshot()
  const wl = WORKLOADS[snap.wl]
  const step = wl.max > 300 ? 10 : wl.max > 60 ? 2 : 1
  // local slider state so dragging stays smooth between 4 Hz snapshots
  const [rate, setRate] = useState(snap.rps)
  const [skew, setSkew] = useState(snap.skew)
  useEffect(() => setRate(snap.rps), [snap.rps])
  useEffect(() => setSkew(snap.skew), [snap.skew])
  const load = snap.capacity ? rate / snap.capacity : 0
  const top = snap.topClientShare

  return (
    <Card style={{ animationDelay: "200ms" }}>
      <CardHeader>
        <CardTitle>Load</CardTitle>
      </CardHeader>
      <CardContent className="flex flex-col gap-6">
        <Field label="Workload" htmlFor="workload" hint={wl.hint}>
          <Select value={snap.wl} onValueChange={(v) => controller.setWorkload(v as WorkloadId)}>
            <SelectTrigger id="workload" className="w-full">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              {Object.values(WORKLOADS).map((w) => (
                <SelectItem key={w.id} value={w.id}>
                  {w.name}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        </Field>
        <Field label="Request rate" htmlFor="rate" value={`${rate} req/s`} hint={`${Math.round(load * 100)}% of total pod CPU`}>
          <Slider
            id="rate"
            min={step}
            max={wl.max}
            step={step}
            value={[rate]}
            onValueChange={([v]) => {
              setRate(v)
              controller.setRate(v)
            }}
          />
        </Field>
        <Field label="Client skew" htmlFor="skew" value={skew.toFixed(2)} hint={`Busiest client sends ${(top * 100).toFixed(top < 0.1 ? 1 : 0)}% of traffic`}>
          <Slider
            id="skew"
            min={0}
            max={1.4}
            step={0.05}
            value={[skew]}
            onValueChange={([v]) => {
              setSkew(v)
              controller.setSkew(v)
            }}
          />
        </Field>
      </CardContent>
    </Card>
  )
}
