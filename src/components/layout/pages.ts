import { ActivityIcon, GaugeIcon, LayoutDashboardIcon, RocketIcon, ServerIcon, ShieldCheckIcon, type LucideIcon } from "lucide-react"
import { useEffect, useState } from "react"

export type PageId = "overview" | "traffic" | "deployments" | "autoscaling" | "cluster" | "resilience"

export const PAGES: { id: PageId; label: string; icon: LucideIcon; blurb: string }[] = [
  { id: "overview", label: "Overview", icon: LayoutDashboardIcon, blurb: "Live traffic, health and recent events." },
  { id: "traffic", label: "Traffic", icon: ActivityIcon, blurb: "Load, balancing algorithm and how each one compares." },
  { id: "deployments", label: "Deployments", icon: RocketIcon, blurb: "Releases, rollouts, database migrations and pods." },
  { id: "autoscaling", label: "Autoscaling", icon: GaugeIcon, blurb: "HPA, traffic forecast and capacity planning." },
  { id: "cluster", label: "Cluster", icon: ServerIcon, blurb: "Nodes, availability zones, scheduling and cost." },
  { id: "resilience", label: "Resilience", icon: ShieldCheckIcon, blurb: "Retries, circuit breaking, rate limits, shedding and the database." },
]

const read = (): PageId => {
  const h = window.location.hash.replace(/^#\/?/, "")
  return (PAGES.find((p) => p.id === h)?.id ?? "overview") as PageId
}

/** current page from the URL hash, so pages can be linked */
export function usePage(): [PageId, (p: PageId) => void] {
  const [page, setPage] = useState<PageId>(read)
  useEffect(() => {
    const on = () => setPage(read())
    window.addEventListener("hashchange", on)
    return () => window.removeEventListener("hashchange", on)
  }, [])
  const go = (p: PageId) => {
    if (p !== page) window.location.hash = `/${p}`
    window.scrollTo({ top: 0 })
  }
  return [page, go]
}
