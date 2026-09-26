import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { cn } from "@/lib/utils"
import { useSimSnapshot } from "@/sim/controller"

const CODES: { code: string; label: string; cls: string }[] = [
  { code: "200", label: "200 OK", cls: "bg-success" },
  { code: "429", label: "429 Rate limited", cls: "bg-warning" },
  { code: "500", label: "500 App error", cls: "bg-destructive" },
  { code: "502", label: "502 Connection reset", cls: "bg-destructive/80" },
  { code: "503", label: "503 Queue full or shed", cls: "bg-destructive/60" },
  { code: "504", label: "504 Timeout", cls: "bg-destructive/40" },
]

export function CodesCard() {
  const snap = useSimSnapshot()
  const total = Object.values(snap.codes).reduce((a, b) => a + b, 0) || 1
  return (
    <Card>
      <CardHeader>
        <CardTitle>Responses</CardTitle>
        <CardDescription>Status codes clients got over the last 3 s.</CardDescription>
      </CardHeader>
      <CardContent className="flex flex-col gap-4">
        <div className="flex h-3 overflow-hidden rounded-full bg-muted">
          {CODES.map((c) => (
            <span key={c.code} className={cn("h-full transition-[width] duration-500", c.cls)} style={{ width: `${((snap.codes[c.code] ?? 0) / total) * 100}%` }} />
          ))}
        </div>
        <ul className="flex flex-col gap-2 text-sm">
          {CODES.map((c) => {
            const n = snap.codes[c.code] ?? 0
            return (
              <li key={c.code} className={cn("flex items-center gap-2", !n && "text-muted-foreground")}>
                <span className={cn("size-2.5 rounded-[3px]", c.cls)} />
                <span className="flex-1">{c.label}</span>
                <span className="tabular-nums">{((n / total) * 100).toFixed(n && n / total < 0.1 ? 1 : 0)}%</span>
              </li>
            )
          })}
        </ul>
      </CardContent>
    </Card>
  )
}
