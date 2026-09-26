import { CheckIcon, LockIcon, PlayIcon } from "lucide-react"

import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Progress } from "@/components/ui/progress"
import { cn } from "@/lib/utils"
import { MIGRATIONS } from "@/sim/catalog"
import { controller, useSimSnapshot } from "@/sim/controller"

export function MigrationsCard() {
  const snap = useSimSnapshot()
  const running = snap.migration
  return (
    <Card>
      <CardHeader>
        <CardTitle>Database migrations</CardTitle>
        <CardDescription>Schema changes on the orders table, which half of all queries touch.</CardDescription>
      </CardHeader>
      <CardContent className="flex flex-col gap-2">
        {MIGRATIONS.map((m) => {
          const isRunning = running?.id === m.id
          const done = snap.migrationsRun.includes(m.id)
          return (
            <div key={m.id} className={cn("flex flex-col gap-2 rounded-lg border px-3 py-2.5 transition-colors", isRunning && "border-primary")}>
              <div className="flex items-start justify-between gap-3">
                <div className="min-w-0">
                  <div className="text-sm font-medium">{m.name}</div>
                  <div className="font-mono text-xs text-muted-foreground">{m.id}</div>
                </div>
                {isRunning ? (
                  running.locked ? (
                    <Badge variant="destructive">
                      <LockIcon />
                      Table locked
                    </Badge>
                  ) : (
                    <Badge variant="outline">Running</Badge>
                  )
                ) : done ? (
                  <Badge variant="outline" className="text-success">
                    <CheckIcon />
                    Applied
                  </Badge>
                ) : (
                  <Button size="sm" variant="outline" disabled={!!running} onClick={() => controller.runMigration(m.id)}>
                    <PlayIcon />
                    Run
                  </Button>
                )}
              </div>
              {isRunning && <Progress value={running.progress * 100} />}
              <p className="text-xs leading-relaxed text-muted-foreground">{m.note}</p>
            </div>
          )
        })}
      </CardContent>
    </Card>
  )
}
