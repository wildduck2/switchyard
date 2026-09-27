import { Badge } from "@/ui/badge"
import { Card, CardDescription, CardHeader, CardTitle } from "@/ui/card"
import { Progress } from "@/ui/progress"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/ui/table"
import { TONE } from "@/dashboard/common"
import { cn } from "@/lib/utils"
import { BALANCER_BY_ID } from "@/sim/algorithms"
import { useSimSnapshot } from "@/sim/controller"
import { fmtMs } from "@/sim/format"

export function RaceCard() {
  const snap = useSimSnapshot()
  const rows = snap.race ?? []
  const max = Math.max(1, ...rows.map((r) => (Number.isFinite(r.p99) ? r.p99 : 0)))
  return (
    <Card className="pb-2">
      <CardHeader>
        <CardTitle>Head to head</CardTitle>
        <CardDescription>The same 60 s of traffic through each algorithm, with the current pods, load and settings. Runs in the background.</CardDescription>
      </CardHeader>
      <Table className="min-w-[560px]">
        <TableHeader>
          <TableRow className="hover:bg-transparent">
            <TableHead>Algorithm</TableHead>
            <TableHead className="w-1/2">p99 latency</TableHead>
            <TableHead className="text-right">Errors</TableHead>
            <TableHead className="text-right">OOMKills</TableHead>
            <TableHead className="text-right">Busiest pod</TableHead>
          </TableRow>
        </TableHeader>
        <TableBody>
          {rows.length === 0 && (
            <TableRow>
              <TableCell colSpan={5} className="text-muted-foreground">
                <span className="inline-flex items-center gap-2">
                  <span className="size-2 animate-pulse rounded-full bg-warning" />
                  Simulating…
                </span>
              </TableCell>
            </TableRow>
          )}
          {rows.map((r, i) => {
            const [v, u] = fmtMs(r.p99)
            return (
              <TableRow key={r.id} className="animate-in fade-in-0 duration-300">
                <TableCell className="font-medium">
                  {BALANCER_BY_ID[r.id]?.name ?? r.id}
                  {r.id === snap.alg && <Badge className="ml-2 px-1.5 py-0 text-[11px]">Live</Badge>}
                </TableCell>
                <TableCell>
                  <div className="flex items-center gap-3">
                    <Progress value={Number.isFinite(r.p99) ? Math.max(2, (r.p99 / max) * 100) : 0} indicatorClassName={i === 0 ? TONE.default : TONE.muted} className="h-2" />
                    <span className="min-w-16 text-right">
                      {v} {u}
                    </span>
                  </div>
                </TableCell>
                <TableCell className={cn("text-right", r.err > 0.01 && "text-destructive")}>{(r.err * 100).toFixed(1)}%</TableCell>
                <TableCell className={cn("text-right", r.ooms > 0 && "text-destructive")}>{r.ooms}</TableCell>
                <TableCell className="text-right">{Math.round(r.busiest * 100)}% CPU</TableCell>
              </TableRow>
            )
          })}
        </TableBody>
      </Table>
    </Card>
  )
}
