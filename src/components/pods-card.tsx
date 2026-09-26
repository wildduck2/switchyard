import { MinusIcon, PlusIcon } from "lucide-react"

import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Card, CardAction, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Progress } from "@/components/ui/progress"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table"
import { cn } from "@/lib/utils"
import { MEMS, QMAX, VCPUS, WORKER_OPTIONS } from "@/sim/constants"
import { controller, useSimSnapshot, type PodRow } from "@/sim/controller"
import { memLabel } from "@/sim/format"

const STATE: Record<PodRow["state"], { label: string; dot: string; variant: "outline" | "destructive" }> = {
  running: { label: "Running", dot: "bg-success", variant: "outline" },
  starting: { label: "Starting", dot: "bg-warning animate-pulse", variant: "outline" },
  oom: { label: "OOMKilled", dot: "bg-destructive", variant: "destructive" },
  error: { label: "Crashed", dot: "bg-destructive", variant: "destructive" },
  terminating: { label: "Terminating", dot: "bg-muted-foreground", variant: "outline" },
}

function PickNumber({
  value,
  options,
  label,
  format = String,
  onChange,
  disabled,
}: {
  value: number
  options: number[]
  label: string
  format?: (v: number) => string
  onChange: (v: number) => void
  disabled?: boolean
}) {
  return (
    <Select value={String(value)} onValueChange={(v) => onChange(Number(v))} disabled={disabled}>
      <SelectTrigger size="sm" className="min-w-16 px-2.5" aria-label={label}>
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
  )
}

function Meter({ value, text, tone }: { value: number; text: string; tone?: "warning" | "destructive" }) {
  return (
    <div className="flex items-center gap-2">
      <Progress value={value * 100} tone={tone ?? "default"} className="w-10" />
      <span className="min-w-11 text-[13px] text-muted-foreground tabular-nums">{text}</span>
    </div>
  )
}

export function PodsCard() {
  const snap = useSimSnapshot()
  const live = snap.pods.filter((p) => !p.removed).length
  return (
    <Card className="pb-2" style={{ animationDelay: "220ms" }}>
      <CardHeader>
        <CardTitle>Pods</CardTitle>
        <CardDescription>
          Workers is how many requests a pod handles at once. Extra requests wait in a queue of {QMAX}; past that the pod answers 503.
        </CardDescription>
        <CardAction className="flex items-center gap-2">
          <span className="mr-1 text-sm text-muted-foreground">Replicas</span>
          <Button variant="outline" size="icon-sm" onClick={() => controller.scaleDown()} disabled={!snap.canScaleDown} aria-label="Remove a pod">
            <MinusIcon />
          </Button>
          <output className="min-w-5 text-center font-semibold tabular-nums">{live}</output>
          <Button variant="outline" size="icon-sm" onClick={() => controller.scaleUp()} disabled={!snap.canScaleUp} aria-label="Add a pod">
            <PlusIcon />
          </Button>
        </CardAction>
      </CardHeader>
      <Table className="min-w-[940px] [&_td:not(:first-child):not(:last-child)]:px-2 [&_th:not(:first-child):not(:last-child)]:px-2">
        <TableHeader>
          <TableRow className="hover:bg-transparent">
            <TableHead>Pod</TableHead>
            <TableHead>Status</TableHead>
            <TableHead>vCPU</TableHead>
            <TableHead>Memory</TableHead>
            <TableHead>Workers</TableHead>
            <TableHead>Busy</TableHead>
            <TableHead>Queue</TableHead>
            <TableHead>CPU</TableHead>
            <TableHead>Memory used</TableHead>
            <TableHead className="text-right">Restarts</TableHead>
            <TableHead>
              <span className="sr-only">Action</span>
            </TableHead>
          </TableRow>
        </TableHeader>
        <TableBody>
          {snap.pods.map((p) => {
            const st = STATE[p.state]
            const memFrac = p.mem / p.memLimit
            const failed = p.state === "oom" || p.state === "error"
            return (
              <TableRow key={p.slot} className={cn(failed && "bg-destructive/5", p.removed && "opacity-50")}>
                <TableCell>
                  <span className="inline-flex items-center gap-2 font-mono text-[13px] font-medium">
                    <span className="size-2 rounded-full" style={{ background: `var(--pod-${p.slot + 1})` }} />
                    {p.name}
                  </span>
                </TableCell>
                <TableCell>
                  <Badge variant={st.variant}>
                    <span className={cn("size-1.5 rounded-full", st.dot)} />
                    {st.label}
                  </Badge>
                </TableCell>
                <TableCell>
                  <PickNumber value={p.vcpu} options={VCPUS} label={`${p.name} vCPU`} onChange={(v) => controller.setPodVcpu(p.slot, v)} disabled={p.removed} />
                </TableCell>
                <TableCell>
                  <PickNumber
                    value={p.memLimit}
                    options={MEMS}
                    label={`${p.name} memory limit`}
                    format={memLabel}
                    onChange={(v) => controller.setPodMem(p.slot, v)}
                    disabled={p.removed}
                  />
                </TableCell>
                <TableCell>
                  <PickNumber
                    value={p.workers}
                    options={WORKER_OPTIONS}
                    label={`${p.name} workers`}
                    onChange={(v) => controller.setPodWorkers(p.slot, v)}
                    disabled={p.removed}
                  />
                </TableCell>
                <TableCell>
                  <Meter value={p.active / p.workers} text={`${p.active}/${p.workers}`} tone={p.active >= p.workers ? "warning" : undefined} />
                </TableCell>
                <TableCell>
                  <Meter
                    value={p.queue / QMAX}
                    text={`${p.queue}/${QMAX}`}
                    tone={p.queue >= QMAX ? "destructive" : p.queue > 0 ? "warning" : undefined}
                  />
                </TableCell>
                <TableCell>
                  <Meter value={p.cpu} text={`${Math.round(p.cpu * p.vcpu * 1000)}m`} tone={p.cpu >= 0.95 ? "destructive" : p.cpu >= 0.8 ? "warning" : undefined} />
                </TableCell>
                <TableCell>
                  <Meter
                    value={Math.min(1, memFrac)}
                    text={`${Math.round(p.mem)}Mi`}
                    tone={memFrac > 0.9 ? "destructive" : memFrac > 0.75 ? "warning" : undefined}
                  />
                </TableCell>
                <TableCell className={cn("text-right", p.restarts > 0 && "text-destructive")}>{p.restarts}</TableCell>
                <TableCell className="text-right">
                  <Button
                    variant="ghost"
                    size="sm"
                    className="text-muted-foreground hover:text-destructive"
                    onClick={() => controller.killPod(p.slot)}
                    disabled={p.down || p.removed}
                  >
                    Kill
                  </Button>
                </TableCell>
              </TableRow>
            )
          })}
        </TableBody>
      </Table>
    </Card>
  )
}
