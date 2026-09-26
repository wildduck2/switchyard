import { HashRing } from "@/components/charts"
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { RadioGroup, RadioGroupItem } from "@/components/ui/radio-group"
import { cn } from "@/lib/utils"
import { BALANCERS } from "@/sim/algorithms"
import { controller, useSimSnapshot } from "@/sim/controller"
import { pct } from "@/sim/format"

export function AlgorithmCard() {
  const snap = useSimSnapshot()
  const move = snap.lastMove
  return (
    <Card>
      <CardHeader>
        <CardTitle>Balancing algorithm</CardTitle>
        <CardDescription>How the load balancer picks a pod.</CardDescription>
      </CardHeader>
      <CardContent>
        <RadioGroup value={snap.alg} onValueChange={(v) => controller.setAlg(v)} className="gap-1.5" aria-label="Algorithm">
          {BALANCERS.map((b) => (
            <label
              key={b.id}
              htmlFor={`alg-${b.id}`}
              className={cn(
                "flex cursor-pointer items-center gap-3 rounded-lg border px-3 py-2.5 transition-colors duration-200 hover:bg-accent/60",
                snap.alg === b.id && "border-primary",
              )}
            >
              <RadioGroupItem id={`alg-${b.id}`} value={b.id} />
              <span className="min-w-0">
                <span className="block text-sm leading-tight font-medium">{b.name}</span>
                <span className="block text-xs text-muted-foreground">{b.description}</span>
              </span>
            </label>
          ))}
        </RadioGroup>
        {snap.alg === "ch" && (
          <div className="mt-4 flex items-center gap-4 border-t pt-4 animate-in fade-in-0 slide-in-from-top-1 duration-300">
            <HashRing />
            <p className="text-xs leading-relaxed text-muted-foreground">
              {move ? (
                <>
                  <span className="font-medium text-foreground">{move.label}:</span> {pct(move.ring)} of clients moved. Hash mod N would move {pct(move.mod)}.
                </>
              ) : (
                "Ticks are virtual nodes, dots are the busiest clients in their pod's color. Kill or scale a pod to see how few clients move."
              )}
            </p>
          </div>
        )}
      </CardContent>
    </Card>
  )
}
