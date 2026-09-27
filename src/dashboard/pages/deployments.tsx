import { HistoryCard } from "@/dashboard/deploy/history-card"
import { MigrationsCard } from "@/dashboard/deploy/migrations-card"
import { ReleaseCard } from "@/dashboard/deploy/release-card"
import { TemplateCard } from "@/dashboard/deploy/template-card"
import { LatencyCard } from "@/dashboard/latency-card"
import { PodsCard } from "@/dashboard/pods-card"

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
