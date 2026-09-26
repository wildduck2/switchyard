import { useEffect, useState } from "react"

import { Hint } from "@/components/common"
import { Button } from "@/components/ui/button"
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Label } from "@/components/ui/label"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { cn } from "@/lib/utils"
import { MEMS, VCPUS, WORKER_OPTIONS } from "@/sim/constants"
import { controller, useSimSnapshot } from "@/sim/controller"
import { memLabel } from "@/sim/format"
import type { PodTemplate } from "@/sim/types"
import { WORKLOADS } from "@/sim/workloads"

function Pick({ id, label, value, options, format = String, onChange }: { id: string; label: string; value: number; options: number[]; format?: (v: number) => string; onChange: (v: number) => void }) {
  return (
    <div className="flex flex-col gap-2">
      <Label htmlFor={id}>{label}</Label>
      <Select value={String(value)} onValueChange={(v) => onChange(Number(v))}>
        <SelectTrigger id={id} className="w-full">
          <SelectValue />
        </SelectTrigger>
        <SelectContent>
          {options.map((o) => (
            <SelectItem key={o} value={String(o)}>
              {format(o)}
            </SelectItem>
          ))}
        </SelectContent>
      </Select>
    </div>
  )
}

export function TemplateCard() {
  const snap = useSimSnapshot()
  const cur = snap.current.template
  const [t, setT] = useState<PodTemplate>(cur)
  const rev = snap.current.revision
  const curT = snap.current.template
  useEffect(() => setT(curT), [rev]) // reset the form when a new revision lands
  const wl = WORKLOADS[snap.wl]
  const peak = wl.base + t.workers * wl.mem
  const over = peak > t.mem
  const changed = t.vcpu !== cur.vcpu || t.mem !== cur.mem || t.workers !== cur.workers
  const busy = !!snap.rollout && snap.rollout.state !== "complete" && snap.rollout.state !== "rolledback"
  const node = snap.nodes.find((n) => n.ready)

  return (
    <Card>
      <CardHeader>
        <CardTitle>Pod template</CardTitle>
        <CardDescription>Resources for every pod. Changing them rolls out a new revision, like editing a Deployment.</CardDescription>
      </CardHeader>
      <CardContent className="flex flex-col gap-5">
        <div className="grid grid-cols-3 gap-3">
          <Pick id="tpl-cpu" label="vCPU" value={t.vcpu} options={VCPUS} onChange={(v) => setT({ ...t, vcpu: v })} />
          <Pick id="tpl-mem" label="Memory" value={t.mem} options={MEMS} format={memLabel} onChange={(v) => setT({ ...t, mem: v })} />
          <Pick id="tpl-workers" label="Workers" value={t.workers} options={WORKER_OPTIONS} onChange={(v) => setT({ ...t, workers: v })} />
        </div>
        <div className="flex flex-col gap-1.5 rounded-lg bg-muted/60 px-3 py-2.5 text-sm">
          <div className="flex justify-between gap-2">
            <span className="text-muted-foreground">Peak memory, all workers busy</span>
            <span className={cn("whitespace-nowrap font-medium tabular-nums", over && "text-destructive")}>
              {Math.round(peak)} of {t.mem} MiB
            </span>
          </div>
          <div className="flex justify-between gap-2">
            <span className="text-muted-foreground">Max throughput per pod</span>
            <span className="whitespace-nowrap font-medium tabular-nums">{Math.round((t.vcpu * 1000) / wl.cpu)} req/s</span>
          </div>
          {node && (
            <div className="flex justify-between gap-2">
              <span className="text-muted-foreground">Pods per {node.type} node</span>
              <span className="whitespace-nowrap font-medium tabular-nums">{Math.max(0, Math.min(Math.floor(node.cpu / t.vcpu), Math.floor(node.mem / t.mem)))}</span>
            </div>
          )}
        </div>
        {over && <Hint className="text-destructive">A pod with every worker busy would use more memory than its limit and get OOMKilled.</Hint>}
        <Button variant="outline" disabled={!changed || busy} onClick={() => controller.deploy({ template: t, strategy: "rolling", autoRollback: true })}>
          {busy ? "Wait for the current rollout" : changed ? "Roll out this change" : "No changes"}
        </Button>
      </CardContent>
    </Card>
  )
}
