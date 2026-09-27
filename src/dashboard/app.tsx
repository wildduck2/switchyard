import { useEffect } from "react"

import { SimSidebar } from "@/dashboard/layout/sidebar"
import { TopBar } from "@/dashboard/layout/topbar"
import { goSim, type PageId } from "@/dashboard/layout/pages"
import { AutoscalingPage } from "@/dashboard/pages/autoscaling"
import { ClusterPage } from "@/dashboard/pages/cluster"
import { DeploymentsPage } from "@/dashboard/pages/deployments"
import { OverviewPage } from "@/dashboard/pages/overview"
import { ResiliencePage } from "@/dashboard/pages/resilience"
import { TrafficPage } from "@/dashboard/pages/traffic"
import { controller } from "@/sim/controller"
import { SidebarInset, SidebarProvider } from "@/ui/sidebar"

/** The cloud simulator. Loaded on demand; the simulation only runs while it is open. */
export default function SimApp({ page }: { page: PageId }) {
  useEffect(() => {
    controller.startLoop()
    return () => controller.stopLoop()
  }, [])
  return (
    <SidebarProvider>
      <SimSidebar page={page} />
      <SidebarInset className="min-w-0 bg-page">
        <TopBar page={page} />
        <main key={page} className="mx-auto w-full max-w-[1400px] flex-1 px-4 py-5 md:px-6 md:py-6">
          {page === "overview" && <OverviewPage go={goSim} />}
          {page === "traffic" && <TrafficPage />}
          {page === "deployments" && <DeploymentsPage />}
          {page === "autoscaling" && <AutoscalingPage />}
          {page === "cluster" && <ClusterPage />}
          {page === "resilience" && <ResiliencePage />}
        </main>
      </SidebarInset>
    </SidebarProvider>
  )
}
