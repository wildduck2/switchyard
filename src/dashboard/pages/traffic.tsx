import { AlgorithmCard } from "@/dashboard/algorithm-card"
import { CodesCard } from "@/dashboard/codes-card"
import { LatencyCard } from "@/dashboard/latency-card"
import { LoadCard } from "@/dashboard/load-card"
import { RaceCard } from "@/dashboard/race-card"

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
