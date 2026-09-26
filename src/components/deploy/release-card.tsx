import { PauseIcon, PlayIcon, RocketIcon, Undo2Icon } from "lucide-react"
import { useState } from "react"

import { Hint } from "@/components/common"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Card, CardAction, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Label } from "@/components/ui/label"
import { Progress } from "@/components/ui/progress"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { Switch } from "@/components/ui/switch"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table"
import { Tabs, TabsList, TabsTrigger } from "@/components/ui/tabs"
import { cn } from "@/lib/utils"
import { RELEASES } from "@/sim/catalog"
import { controller, useSimSnapshot } from "@/sim/controller"
import { fmtMs } from "@/sim/format"
import type { ReleaseQuality, Strategy } from "@/sim/types"

export const STRATEGIES: Record<Strategy, { label: string; note: string }> = {
  rolling: { label: "Rolling", note: "Replace pods one at a time: start a new pod, wait until it passes health checks, then stop an old one." },
  canary: { label: "Canary", note: "Start one new pod next to the old ones, compare its errors and latency for 12 s, then roll out the rest." },
  bluegreen: { label: "Blue/green", note: "Start a full new set on the side, switch all traffic at once, and keep the old set 12 s for instant rollback." },
}

const STATE_BADGE: Record<string, string> = {
  progressing: "border-warning/40 bg-warning/10 text-warning",
  analyzing: "border-warning/40 bg-warning/10 text-warning",
  paused: "",
  complete: "border-success/40 bg-success/10 text-success",
  rolledback: "border-destructive/30 bg-destructive/10 text-destructive",
}

export const stateLabel = (s: string) => (s === "rolledback" ? "Rolled back" : s[0].toUpperCase() + s.slice(1))

function nextSemver(id: string) {
  const m = /^v(\d+)\.(\d+)\.(\d+)$/.exec(id)
  return m ? `v${m[1]}.${Number(m[2]) + 1}.0` : id
}

export function ReleaseCard() {
  const snap = useSimSnapshot()
  const [quality, setQuality] = useState<ReleaseQuality>("healthy")
  const [strategy, setStrategy] = useState<Strategy>("canary")
  const [auto, setAuto] = useState(true)
  const ro = snap.rollout && snap.rollout.state !== "complete" && snap.rollout.state !== "rolledback" ? snap.rollout : null
  const live = snap.pods.filter((p) => !p.removed)
  const oldN = ro ? live.filter((p) => p.revision !== ro.revision).length : live.length
  const newN = ro ? live.filter((p) => p.revision === ro.revision).length : 0

  return (
    <Card>
      <CardHeader>
        <CardTitle>Release</CardTitle>
        <CardDescription>
          Running {snap.current.id}, revision {snap.current.revision}. {RELEASES[snap.current.quality].label === "Healthy" ? "" : `Release: ${RELEASES[snap.current.quality].label}.`}
        </CardDescription>
        {ro && (
          <CardAction>
            <Badge variant="outline" className={cn("capitalize", STATE_BADGE[ro.state])}>
              {stateLabel(ro.state)}
            </Badge>
          </CardAction>
        )}
      </CardHeader>
      <CardContent className="flex flex-col gap-5">
        {ro ? (
          <>
            <div className="flex flex-col gap-2">
              <div className="flex items-baseline justify-between gap-2">
                <span className="font-mono text-sm">
                  {ro.from} → <span className="font-semibold">{ro.to}</span>
                </span>
                <span className="text-xs text-muted-foreground">{STRATEGIES[ro.strategy].label}</span>
              </div>
              <Progress value={ro.progress * 100} className="h-2" />
              <p className="text-sm text-muted-foreground">{ro.step}</p>
            </div>
            <div className="flex h-7 overflow-hidden rounded-md border text-[11px] font-medium">
              <div className="flex items-center justify-center bg-muted transition-[width] duration-500" style={{ width: `${(oldN / Math.max(1, oldN + newN)) * 100}%` }}>
                {oldN > 0 && `${ro.from} · ${oldN}`}
              </div>
              <div
                className="flex items-center justify-center bg-primary text-primary-foreground transition-[width] duration-500"
                style={{ width: `${(newN / Math.max(1, oldN + newN)) * 100}%` }}
              >
                {newN > 0 && `${ro.to} · ${newN}`}
              </div>
            </div>
            <Table>
              <TableHeader>
                <TableRow className="hover:bg-transparent">
                  <TableHead>Version</TableHead>
                  <TableHead className="text-right">Requests</TableHead>
                  <TableHead className="text-right">p99</TableHead>
                  <TableHead className="text-right">Errors</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {[...snap.versionStats]
                  .sort((a, b) => a.revision - b.revision)
                  .map((v) => {
                    const [a, u] = fmtMs(v.p99)
                    const isNew = v.revision === ro.revision
                    return (
                      <TableRow key={v.revision}>
                        <TableCell className="font-mono text-[13px]">
                          {isNew ? ro.to : ro.from}
                          <span className="ml-1.5 text-muted-foreground">rev {v.revision}</span>
                        </TableCell>
                        <TableCell className="text-right">{v.n}</TableCell>
                        <TableCell className="text-right">
                          {a} {u}
                        </TableCell>
                        <TableCell className={cn("text-right", v.err > 0.02 && "text-destructive")}>{(v.err * 100).toFixed(1)}%</TableCell>
                      </TableRow>
                    )
                  })}
              </TableBody>
            </Table>
            <div className="flex flex-wrap gap-2">
              <Button variant="outline" onClick={() => controller.pauseRollout(ro.state !== "paused")}>
                {ro.state === "paused" ? <PlayIcon /> : <PauseIcon />}
                {ro.state === "paused" ? "Resume" : "Pause"}
              </Button>
              <Button variant="outline" className="text-destructive hover:text-destructive" onClick={() => controller.rollback()}>
                <Undo2Icon />
                Roll back
              </Button>
            </div>
          </>
        ) : (
          <>
            <div className="flex flex-col gap-2.5">
              <Label htmlFor="quality">What's in the release</Label>
              <Select value={quality} onValueChange={(v) => setQuality(v as ReleaseQuality)}>
                <SelectTrigger id="quality" className="w-full">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  {Object.entries(RELEASES).map(([id, r]) => (
                    <SelectItem key={id} value={id}>
                      {r.label}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
              <Hint>{RELEASES[quality].note}</Hint>
            </div>
            <div className="flex flex-col gap-2.5">
              <Label>Strategy</Label>
              <Tabs value={strategy} onValueChange={(v) => setStrategy(v as Strategy)}>
                <TabsList className="w-full">
                  {Object.entries(STRATEGIES).map(([id, s]) => (
                    <TabsTrigger key={id} value={id}>
                      {s.label}
                    </TabsTrigger>
                  ))}
                </TabsList>
              </Tabs>
              <Hint>{STRATEGIES[strategy].note}</Hint>
            </div>
            <div className="flex items-center justify-between gap-3">
              <Label htmlFor="auto-rb" className="flex-col items-start gap-1">
                Automatic rollback
                <span className="text-xs font-normal text-muted-foreground">Roll back if errors or p99 get worse than the current version.</span>
              </Label>
              <Switch id="auto-rb" checked={auto} onCheckedChange={setAuto} />
            </div>
            <Button onClick={() => controller.deploy({ quality, strategy, autoRollback: auto })}>
              <RocketIcon />
              Deploy {nextSemver(snap.current.id)}
            </Button>
          </>
        )}
      </CardContent>
    </Card>
  )
}
