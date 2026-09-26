import { AlgorithmCard } from "@/components/algorithm-card"
import { AppHeader } from "@/components/app-header"
import { LatencyCard } from "@/components/latency-card"
import { LoadCard } from "@/components/load-card"
import { PodsCard } from "@/components/pods-card"
import { RaceCard } from "@/components/race-card"
import { StatCards } from "@/components/stat-cards"
import { TrafficCard } from "@/components/traffic-card"

export default function App() {
  return (
    <div className="mx-auto flex max-w-[1260px] flex-col gap-4 px-4 py-6 md:px-8 md:py-9">
      <AppHeader />
      <StatCards />
      <div className="grid gap-4 lg:grid-cols-[minmax(0,1fr)_300px]">
        <div className="flex min-w-0 flex-col gap-4">
          <TrafficCard />
          <LatencyCard />
        </div>
        <div className="flex min-w-0 flex-col gap-4">
          <AlgorithmCard />
          <LoadCard />
        </div>
      </div>
      <PodsCard />
      <RaceCard />
    </div>
  )
}
