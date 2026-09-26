import { HistoryCard } from "@/components/deploy/history-card"
import { MigrationsCard } from "@/components/deploy/migrations-card"
import { ReleaseCard } from "@/components/deploy/release-card"
import { TemplateCard } from "@/components/deploy/template-card"
import { LatencyCard } from "@/components/latency-card"
import { PodsCard } from "@/components/pods-card"

export function DeploymentsPage() {
  return (
    <div className="flex flex-col gap-4">
      <div className="grid gap-4 lg:grid-cols-3">
        <ReleaseCard />
        <TemplateCard />
        <MigrationsCard />
      </div>
      <LatencyCard height={170} />
      <PodsCard />
      <HistoryCard />
    </div>
  )
}
