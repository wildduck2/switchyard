import { Meter, POD_STATE, podColor } from "@/components/common"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Card, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table"
import { cn } from "@/lib/utils"
import { QMAX } from "@/sim/constants"
import { controller, useSimSnapshot } from "@/sim/controller"

export function PodsCard() {
  const snap = useSimSnapshot()
  const ro = snap.rollout && snap.rollout.state !== "complete" && snap.rollout.state !== "rolledback" ? snap.rollout : null
  return (
    <Card className="pb-2">
      <CardHeader>
        <CardTitle>Pods</CardTitle>
        <CardDescription>
          Workers is how many requests a pod handles at once; extra ones wait in a queue of {QMAX}, then get 503.
        </CardDescription>
      </CardHeader>
      <Table className="min-w-[980px] [&_td:not(:first-child):not(:last-child)]:px-2 [&_th:not(:first-child):not(:last-child)]:px-2">
        <TableHeader>
          <TableRow className="hover:bg-transparent">
            <TableHead>Pod</TableHead>
            <TableHead>Version</TableHead>
            <TableHead>Node</TableHead>
            <TableHead>Status</TableHead>
            <TableHead>Busy</TableHead>
            <TableHead>Queue</TableHead>
            <TableHead>CPU</TableHead>
            <TableHead>Memory</TableHead>
            <TableHead className="text-right">Restarts</TableHead>
            <TableHead>
              <span className="sr-only">Action</span>
            </TableHead>
          </TableRow>
        </TableHeader>
        <TableBody>
          {snap.pods.map((p) => {
            const st = POD_STATE[p.state]
            const memFrac = p.mem / p.memLimit
            const failed = p.state === "oom" || p.state === "error" || p.state === "lost"
            const isNew = ro && p.revision === ro.revision
            return (
              <TableRow key={p.uid} className={cn("animate-in fade-in-0 duration-500", failed && "bg-destructive/5", p.removed && "opacity-50")}>
                <TableCell>
                  <span className="inline-flex items-center gap-2 font-mono text-[13px] font-medium" title={p.name}>
                    <span className="size-2 rounded-full" style={{ background: podColor(p.slot) }} />
                    {p.short}
                  </span>
                </TableCell>
                <TableCell>
                  <span className="inline-flex items-center gap-1.5">
                    <Badge variant={isNew ? "default" : "secondary"} className="font-mono">
                      {p.version}
                    </Badge>
                    {p.canary && (
                      <Badge variant="outline" className="border-warning/40 text-warning">
                        canary
                      </Badge>
                    )}
                  </span>
                </TableCell>
                <TableCell className="text-[13px]">
                  {p.node ? (
                    <span>
                      <span className="font-mono">{p.node}</span>
                      <span className="ml-1.5 text-muted-foreground">{p.zone?.slice(-2)}</span>
                    </span>
                  ) : (
                    <span className="text-muted-foreground">unscheduled</span>
                  )}
                </TableCell>
                <TableCell>
                  <Badge variant={st.variant}>
                    <span className={cn("size-1.5 rounded-full", st.dot)} />
                    {st.label}
                  </Badge>
                </TableCell>
                <TableCell>
                  <Meter value={p.active / p.workers} text={`${p.active}/${p.workers}`} tone={p.active >= p.workers ? "warning" : undefined} width="w-10" />
                </TableCell>
                <TableCell>
                  <Meter value={p.queue / QMAX} text={`${p.queue}`} tone={p.queue >= QMAX ? "destructive" : p.queue > 0 ? "warning" : undefined} width="w-10" />
                </TableCell>
                <TableCell>
                  <Meter
                    value={p.cpu}
                    text={`${Math.round(p.cpu * p.vcpu * 1000)}m`}
                    tone={p.cpu >= 0.95 ? "destructive" : p.cpu >= 0.8 ? "warning" : undefined}
                    width="w-10"
                  />
                </TableCell>
                <TableCell>
                  <Meter
                    value={Math.min(1, memFrac)}
                    text={`${Math.round(p.mem)}Mi`}
                    tone={memFrac > 0.9 ? "destructive" : memFrac > 0.75 ? "warning" : undefined}
                    width="w-10"
                  />
                </TableCell>
                <TableCell className={cn("text-right", p.restarts > 0 && "text-destructive")}>{p.restarts}</TableCell>
                <TableCell className="text-right">
                  <Button
                    variant="ghost"
                    size="sm"
                    className="text-muted-foreground hover:text-destructive"
                    onClick={() => controller.killPod(p.uid)}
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
