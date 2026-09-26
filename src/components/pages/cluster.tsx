import { CpuIcon, DollarSignIcon, MemoryStickIcon, PlusIcon, PowerIcon, ServerIcon, TriangleAlertIcon, ZapOffIcon } from "lucide-react"

import { podColor, StatCard, Unit, Value } from "@/components/common"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Card, CardAction, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Label } from "@/components/ui/label"
import { Progress } from "@/components/ui/progress"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { Switch } from "@/components/ui/switch"
import { cn } from "@/lib/utils"
import { INSTANCE_TYPES } from "@/sim/catalog"
import { ZONES } from "@/sim/constants"
import { controller, useSimSnapshot, type NodeRow } from "@/sim/controller"
import type { InstanceTypeId } from "@/sim/types"

function Bar({ used, requested, total }: { used: number; requested: number; total: number }) {
  return (
    <div className="relative h-2 overflow-hidden rounded-full bg-primary/10">
      <div className="absolute inset-y-0 left-0 rounded-full bg-primary/30 transition-[width] duration-500" style={{ width: `${Math.min(100, (requested / total) * 100)}%` }} />
      <div className="absolute inset-y-0 left-0 rounded-full bg-primary transition-[width] duration-500" style={{ width: `${Math.min(100, (used / total) * 100)}%` }} />
    </div>
  )
}

function NodeCard({ n }: { n: NodeRow }) {
  const status = n.provisioning ? "Provisioning" : n.ready ? (n.speed < 1 ? "Degraded" : "Ready") : "NotReady"
  return (
    <div
      className={cn(
        "flex flex-col gap-3 rounded-lg border p-3 transition-colors duration-300 animate-in fade-in-0",
        !n.ready && !n.provisioning && "border-destructive/40 bg-destructive/5",
        n.provisioning && "border-dashed",
      )}
    >
      <div className="flex items-start justify-between gap-2">
        <div className="min-w-0">
          <div className="truncate font-mono text-[13px] font-medium">{n.name}</div>
          <div className="text-xs text-muted-foreground">
            {n.type} · ${n.price.toFixed(3)}/h
          </div>
        </div>
        <Badge
          variant="outline"
          className={cn(
            status === "Ready" && "text-success",
            status === "Degraded" && "border-warning/40 text-warning",
            status === "NotReady" && "border-destructive/30 bg-destructive/10 text-destructive",
            status === "Provisioning" && "text-muted-foreground",
          )}
        >
          {status === "Provisioning" && <span className="size-1.5 animate-pulse rounded-full bg-warning" />}
          {status}
        </Badge>
      </div>
      {n.ready && (
        <>
          <div className="flex flex-col gap-1.5">
            <div className="flex justify-between text-xs">
              <span className="text-muted-foreground">CPU</span>
              <span className="tabular-nums">
                {n.cpuUsed.toFixed(1)} used · {n.cpuReq} of {n.cpu} requested
              </span>
            </div>
            <Bar used={n.cpuUsed} requested={n.cpuReq} total={n.cpu} />
          </div>
          <div className="flex flex-col gap-1.5">
            <div className="flex justify-between text-xs">
              <span className="text-muted-foreground">Memory</span>
              <span className="tabular-nums">
                {(n.memReq / 1024).toFixed(1)} of {(n.mem / 1024).toFixed(1)} GiB requested
              </span>
            </div>
            <Progress value={(n.memReq / n.mem) * 100} tone="muted" />
          </div>
        </>
      )}
      <div className="flex min-h-6 flex-wrap gap-1.5">
        {n.pods.map((p) => (
          <span
            key={p.uid}
            title={`${p.short} · ${p.state}`}
            className={cn(
              "inline-flex items-center gap-1.5 rounded-md border px-1.5 py-0.5 font-mono text-[11px] animate-in zoom-in-95 fade-in-0 duration-300",
              (p.state === "lost" || p.state === "oom" || p.state === "error") && "border-destructive/40 text-destructive",
              (p.state === "starting" || p.state === "pending") && "border-dashed",
            )}
          >
            <span className="size-1.5 rounded-full" style={{ background: podColor(p.slot) }} />
            {p.short}
          </span>
        ))}
        {n.pods.length === 0 && <span className="text-xs text-muted-foreground">{n.provisioning ? "Joining the cluster…" : "No pods"}</span>}
      </div>
      <div className="flex gap-1">
        {n.ready ? (
          <>
            <Button variant="ghost" size="sm" className="h-7 px-2 text-xs text-muted-foreground" onClick={() => controller.toggleNoisy(n.id)}>
              <ZapOffIcon />
              {n.speed < 1 ? "Clear noisy neighbour" : "Noisy neighbour"}
            </Button>
            <Button variant="ghost" size="sm" className="h-7 px-2 text-xs text-muted-foreground hover:text-destructive" onClick={() => controller.failNode(n.id)}>
              <PowerIcon />
              Stop node
            </Button>
          </>
        ) : !n.provisioning ? (
          <Button variant="ghost" size="sm" className="h-7 px-2 text-xs" onClick={() => controller.recoverNode(n.id)}>
            <PowerIcon />
            Start node
          </Button>
        ) : null}
      </div>
    </div>
  )
}

export function ClusterPage() {
  const snap = useSimSnapshot()
  const ready = snap.nodes.filter((n) => n.ready)
  const cpuAlloc = ready.reduce((a, n) => a + n.cpu, 0)
  const cpuReq = ready.reduce((a, n) => a + n.cpuReq, 0)
  const cpuUsed = ready.reduce((a, n) => a + n.cpuUsed, 0)
  const memAlloc = ready.reduce((a, n) => a + n.mem, 0)
  const memReq = ready.reduce((a, n) => a + n.memReq, 0)
  const pending = snap.pods.filter((p) => p.state === "pending")

  return (
    <div className="flex flex-col gap-4">
      <div className="grid grid-cols-2 gap-4 lg:grid-cols-4">
        <StatCard title="Nodes" icon={<ServerIcon />}>
          <Value bad={ready.length < snap.nodes.length}>
            {ready.length}
            <Unit>of {snap.nodes.length} ready</Unit>
          </Value>
          <p className="mt-2 text-xs text-muted-foreground">{ZONES.length - snap.downZones.length} of {ZONES.length} zones up</p>
        </StatCard>
        <StatCard title="CPU" icon={<CpuIcon />} delay={30}>
          <Value>
            {cpuUsed.toFixed(1)}
            <Unit>of {cpuAlloc.toFixed(1)} vCPU used</Unit>
          </Value>
          <div className="mt-3">
            <Bar used={cpuUsed} requested={cpuReq} total={Math.max(0.1, cpuAlloc)} />
          </div>
          <p className="mt-2 text-xs text-muted-foreground">{cpuReq.toFixed(1)} vCPU requested by pods</p>
        </StatCard>
        <StatCard title="Memory" icon={<MemoryStickIcon />} delay={60}>
          <Value>
            {(memReq / 1024).toFixed(1)}
            <Unit>of {(memAlloc / 1024).toFixed(0)} GiB requested</Unit>
          </Value>
          <Progress className="mt-3" value={(memReq / Math.max(1, memAlloc)) * 100} tone="muted" />
        </StatCard>
        <StatCard title="Cost" icon={<DollarSignIcon />} delay={90}>
          <Value>
            ${snap.costPerHour.toFixed(2)}
            <Unit>/ hour</Unit>
          </Value>
          <p className="mt-2 text-xs text-muted-foreground">${(snap.costPerHour * 730).toFixed(0)} a month on demand</p>
        </StatCard>
      </div>

      <Card>
        <CardHeader>
          <CardTitle>Node pool</CardTitle>
          <CardDescription>The scheduler spreads pods across zones, then picks the least loaded node. Pods that fit nowhere stay Pending.</CardDescription>
        </CardHeader>
        <CardContent className="flex flex-wrap items-end gap-x-8 gap-y-4">
          <div className="flex items-center gap-3">
            <Switch id="ca" checked={snap.autoscaler} onCheckedChange={(v) => controller.setClusterAutoscaler(v)} />
            <Label htmlFor="ca" className="flex-col items-start gap-1">
              Cluster autoscaler
              <span className="text-xs font-normal text-muted-foreground">Adds a node when pods are Pending (20 s to boot), removes empty ones.</span>
            </Label>
          </div>
          <div className="flex flex-col gap-2">
            <Label htmlFor="node-type">New nodes</Label>
            <Select value={snap.nodeType} onValueChange={(v) => controller.setNodeType(v as InstanceTypeId)}>
              <SelectTrigger id="node-type" className="w-full sm:w-80">
                <SelectValue />
              </SelectTrigger>
              <SelectContent>
                {Object.values(INSTANCE_TYPES).map((t) => (
                  <SelectItem key={t.id} value={t.id}>
                    {t.id} · {t.vcpu} vCPU · {t.mem / 1024} GiB · ${t.price}/h
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </div>
          <Button variant="outline" onClick={() => controller.addNode()}>
            <PlusIcon />
            Add node
          </Button>
        </CardContent>
      </Card>

      {pending.length > 0 && (
        <div className="flex items-start gap-3 rounded-xl border border-warning/40 bg-warning/5 px-4 py-3 text-sm animate-in fade-in-0">
          <TriangleAlertIcon className="mt-0.5 size-4 shrink-0 text-warning" />
          <div>
            <span className="font-medium">
              {pending.length} pod{pending.length === 1 ? " is" : "s are"} Pending.
            </span>{" "}
            <span className="text-muted-foreground">
              No node has room for {pending[0].vcpu} vCPU and {pending[0].memLimit} MiB.{" "}
              {snap.autoscaler ? "The cluster autoscaler is adding a node." : "Add a node or turn on the cluster autoscaler."}
            </span>
          </div>
        </div>
      )}

      <div className="grid gap-4 lg:grid-cols-3">
        {ZONES.map((z) => {
          const down = snap.downZones.includes(z)
          const nodes = snap.nodes.filter((n) => n.zone === z)
          const pods = nodes.reduce((a, n) => a + n.pods.length, 0)
          return (
            <Card key={z} className={cn(down && "border-destructive/40")}>
              <CardHeader>
                <CardTitle className="font-mono text-sm">{z}</CardTitle>
                <CardDescription>
                  {nodes.length} node{nodes.length === 1 ? "" : "s"} · {pods} pod{pods === 1 ? "" : "s"}
                </CardDescription>
                <CardAction>
                  {down ? (
                    <Button size="sm" variant="outline" onClick={() => controller.recoverZone(z)}>
                      Recover zone
                    </Button>
                  ) : (
                    <Button size="sm" variant="ghost" className="text-muted-foreground hover:text-destructive" onClick={() => controller.failZone(z)}>
                      Fail zone
                    </Button>
                  )}
                </CardAction>
              </CardHeader>
              <CardContent className="flex flex-col gap-3">
                {down && (
                  <p className="rounded-md bg-destructive/10 px-3 py-2 text-xs text-destructive">Zone outage: nodes here are unreachable and their pods were rescheduled.</p>
                )}
                {nodes.map((n) => (
                  <NodeCard key={n.id} n={n} />
                ))}
                {nodes.length === 0 && <p className="text-sm text-muted-foreground">No nodes in this zone.</p>}
              </CardContent>
            </Card>
          )
        })}
      </div>
    </div>
  )
}
