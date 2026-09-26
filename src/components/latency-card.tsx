import { LatencyChart } from "@/components/charts"
import { Card, CardAction, CardContent, CardHeader, CardTitle } from "@/components/ui/card"

export function LatencyCard({ height }: { height?: number }) {
  return (
    <Card style={{ animationDelay: "180ms" }}>
      <CardHeader>
        <CardTitle>Latency</CardTitle>
        <CardAction className="flex items-center gap-4 text-xs text-muted-foreground">
          <span className="inline-flex items-center gap-1.5">
            <span className="h-0.5 w-3 rounded bg-primary" />
            p99
          </span>
          <span className="inline-flex items-center gap-1.5">
            <span className="h-2.5 w-1.5 rounded-[2px] bg-destructive" />
            Errors
          </span>
          <span className="inline-flex items-center gap-1.5">
            <span className="w-3 border-t border-dashed border-muted-foreground" />
            Event
          </span>
        </CardAction>
      </CardHeader>
      <CardContent className="px-3">
        <LatencyChart height={height} />
      </CardContent>
    </Card>
  )
}
