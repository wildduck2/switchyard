import { useRoute } from "@/app/router"
import { AppShell } from "@/app/shell"
import { TooltipProvider } from "@/ui/tooltip"

export default function App() {
  const { route, query } = useRoute()
  return (
    <TooltipProvider>
      <AppShell route={route} query={query} />
    </TooltipProvider>
  )
}
