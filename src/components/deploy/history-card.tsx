import { clock } from "@/components/common"
import { STRATEGIES, stateLabel } from "@/components/deploy/release-card"
import { Badge } from "@/components/ui/badge"
import { Card, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table"
import { cn } from "@/lib/utils"
import { RELEASES } from "@/sim/catalog"
import { useSimSnapshot } from "@/sim/controller"

export function HistoryCard() {
  const snap = useSimSnapshot()
  return (
    <Card className="pb-2">
      <CardHeader>
        <CardTitle>Rollout history</CardTitle>
        <CardDescription>Every revision since the scenario started.</CardDescription>
      </CardHeader>
      <Table className="min-w-[720px]">
        <TableHeader>
          <TableRow className="hover:bg-transparent">
            <TableHead>Revision</TableHead>
            <TableHead>Change</TableHead>
            <TableHead>Release</TableHead>
            <TableHead>Strategy</TableHead>
            <TableHead>Result</TableHead>
            <TableHead className="text-right">Started</TableHead>
            <TableHead className="text-right">Took</TableHead>
          </TableRow>
        </TableHeader>
        <TableBody>
          {snap.history.length === 0 && (
            <TableRow>
              <TableCell colSpan={7} className="text-muted-foreground">
                No rollouts yet. Deploy a release above.
              </TableCell>
            </TableRow>
          )}
          {snap.history.map((r) => (
            <TableRow key={r.id}>
              <TableCell className="font-mono text-[13px]">#{r.revision}</TableCell>
              <TableCell className="font-mono text-[13px]">
                {r.from} → {r.to}
              </TableCell>
              <TableCell>{RELEASES[r.quality].label}</TableCell>
              <TableCell>{STRATEGIES[r.strategy].label}</TableCell>
              <TableCell className="max-w-[280px] whitespace-normal">
                <Badge
                  variant="outline"
                  className={cn(r.state === "complete" && "text-success", r.state === "rolledback" && "border-destructive/30 bg-destructive/10 text-destructive")}
                >
                  {stateLabel(r.state)}
                </Badge>
                {r.reason && <span className="ml-2 text-xs text-muted-foreground">{r.reason}</span>}
              </TableCell>
              <TableCell className="text-right font-mono text-[13px] text-muted-foreground">{clock(r.startedAt)}</TableCell>
              <TableCell className="text-right">{r.endedAt !== null ? `${Math.round((r.endedAt - r.startedAt) / 1000)} s` : "…"}</TableCell>
            </TableRow>
          ))}
        </TableBody>
      </Table>
    </Card>
  )
}
