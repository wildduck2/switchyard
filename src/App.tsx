import { Sidebar } from "@/components/layout/sidebar"
import { TopBar } from "@/components/layout/topbar"
import { usePage } from "@/components/layout/pages"
import { AutoscalingPage } from "@/components/pages/autoscaling"
import { ClusterPage } from "@/components/pages/cluster"
import { DeploymentsPage } from "@/components/pages/deployments"
import { OverviewPage } from "@/components/pages/overview"
import { ResiliencePage } from "@/components/pages/resilience"
import { TrafficPage } from "@/components/pages/traffic"

export default function App() {
  const [page, go] = usePage()
  return (
    <div className="flex min-h-svh">
      <Sidebar page={page} onNavigate={go} />
      <div className="flex min-w-0 flex-1 flex-col">
        <TopBar page={page} onNavigate={go} />
        <main key={page} className="mx-auto w-full max-w-[1400px] flex-1 px-4 py-5 md:px-6 md:py-6">
          {page === "overview" && <OverviewPage go={go} />}
          {page === "traffic" && <TrafficPage />}
          {page === "deployments" && <DeploymentsPage />}
          {page === "autoscaling" && <AutoscalingPage />}
          {page === "cluster" && <ClusterPage />}
          {page === "resilience" && <ResiliencePage />}
        </main>
      </div>
    </div>
  )
}
