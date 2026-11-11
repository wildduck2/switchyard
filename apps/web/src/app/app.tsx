import { useRoute } from "@/app/use-route"
import { AppShell } from "@/app/shell"
import { LandingShell } from "@/app/landing"
import { TooltipProvider } from "@/ui/tooltip"

export default function App() {
  const { route, query } = useRoute()
  return (
    <TooltipProvider>
      {/* the catalog is the front door: a top bar, no sidebar. Every other page keeps the app shell. */}
      {route.page === "catalog" ? <LandingShell /> : <AppShell route={route} query={query} />}
    </TooltipProvider>
  )
}
