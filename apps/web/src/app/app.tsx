import { useRoute } from "@/app/use-route"
import { AppShell } from "@/app/shell"
import { LandingShell } from "@/app/landing"
import { StudyPopup } from "@/study"
import { TooltipProvider } from "@/ui/tooltip"

// the app's top level — the catalog, the sandbox, progress and review — shares the home frame: a
// top bar, no sidebar. The sidebar is for inside a course, so course pages keep the app shell.
const TOP_LEVEL = new Set(["catalog", "sandbox", "progress", "review"])

export default function App() {
  const { route, query } = useRoute()
  return (
    <TooltipProvider>
      {TOP_LEVEL.has(route.page) ? <LandingShell route={route} query={query} /> : <AppShell route={route} query={query} />}
      <StudyPopup route={route} />
    </TooltipProvider>
  )
}
