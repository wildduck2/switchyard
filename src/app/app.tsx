import { useRoute } from "@/app/router"
import { LearnApp } from "@/learn/layout/learn-app"
import { TooltipProvider } from "@/ui/tooltip"

export default function App() {
  const { route, query } = useRoute()
  return (
    <TooltipProvider>
      <LearnApp route={route} query={query} />
    </TooltipProvider>
  )
}
