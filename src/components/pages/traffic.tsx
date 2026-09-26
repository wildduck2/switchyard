import { AlgorithmCard } from "@/components/algorithm-card"
import { CodesCard } from "@/components/codes-card"
import { LatencyCard } from "@/components/latency-card"
import { LoadCard } from "@/components/load-card"
import { RaceCard } from "@/components/race-card"

export function TrafficPage() {
  return (
    <div className="flex flex-col gap-4">
      <div className="grid gap-4 lg:grid-cols-3">
        <LoadCard />
        <AlgorithmCard />
        <CodesCard />
      </div>
      <LatencyCard />
      <RaceCard />
    </div>
  )
}
