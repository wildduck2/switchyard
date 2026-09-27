import { ActivityIcon, GaugeIcon, LayoutDashboardIcon, RocketIcon, ServerIcon, ShieldCheckIcon, type LucideIcon } from "lucide-react"

import { navigate, type SimPage } from "@/app/router"

export type PageId = SimPage

export const PAGES: { id: PageId; label: string; icon: LucideIcon; blurb: string }[] = [
  { id: "overview", label: "Overview", icon: LayoutDashboardIcon, blurb: "Live traffic, health and recent events." },
  { id: "traffic", label: "Traffic", icon: ActivityIcon, blurb: "Load, balancing algorithm and how each one compares." },
  { id: "deployments", label: "Deployments", icon: RocketIcon, blurb: "Releases, rollouts, database migrations and pods." },
  { id: "autoscaling", label: "Autoscaling", icon: GaugeIcon, blurb: "HPA, traffic forecast and capacity planning." },
  { id: "cluster", label: "Cluster", icon: ServerIcon, blurb: "Nodes, availability zones, scheduling and cost." },
  { id: "resilience", label: "Resilience", icon: ShieldCheckIcon, blurb: "Retries, circuit breaking, rate limits, shedding and the database." },
]

export const goSim = (p: PageId) => navigate({ area: "sim", page: p })
