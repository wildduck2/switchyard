import { useEffect, useState } from "react"

import { Field } from "@/components/common"
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { Slider } from "@/components/ui/slider"
import { PATTERNS } from "@/sim/catalog"
import { controller, useSimSnapshot } from "@/sim/controller"
import type { PatternId, WorkloadId } from "@/sim/types"
import { WORKLOADS } from "@/sim/workloads"

export function LoadCard() {
  const snap = useSimSnapshot()
  const wl = WORKLOADS[snap.wl]
  const step = wl.max > 300 ? 10 : wl.max > 60 ? 2 : 1
  const [rate, setRate] = useState(snap.rps)
  const [skew, setSkew] = useState(snap.skew)
  useEffect(() => setRate(snap.rps), [snap.rps])
  useEffect(() => setSkew(snap.skew), [snap.skew])
  const load = snap.capacity ? rate / snap.capacity : 0
  const top = snap.topClientShare

  return (
    <Card>
      <CardHeader>
        <CardTitle>Load</CardTitle>
        <CardDescription>What the clients send.</CardDescription>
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
        <Field label="Traffic pattern" htmlFor="pattern" hint={PATTERNS[snap.pattern].note}>
          <Select value={snap.pattern} onValueChange={(v) => controller.setPattern(v as PatternId)}>
            <SelectTrigger id="pattern" className="w-full">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              {Object.entries(PATTERNS).map(([id, p]) => (
                <SelectItem key={id} value={id}>
                  {p.label}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        </Field>
        <Field
          label={snap.pattern === "steady" ? "Request rate" : "Peak request rate"}
          htmlFor="rate"
          value={`${rate} req/s`}
          hint={`${Math.round(load * 100)}% of what the ready pods can serve at full CPU`}
        >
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
        <Field label="Client skew" htmlFor="skew" value={skew.toFixed(2)} hint={`Busiest of 500 clients sends ${(top * 100).toFixed(top < 0.1 ? 1 : 0)}% of traffic. Matters for consistent hashing.`}>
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
