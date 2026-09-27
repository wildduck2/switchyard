import { lazy, Suspense } from "react"

import { useRoute } from "@/app/router"
import { LearnApp } from "@/learn/layout/learn-app"
import { TooltipProvider } from "@/ui/tooltip"

const SimApp = lazy(() => import("@/dashboard/app"))

function Loading() {
  return (
    <div className="flex min-h-svh items-center justify-center text-sm text-muted-foreground">
      <span className="inline-flex items-center gap-2">
        <span className="size-2 animate-pulse rounded-full bg-primary" />
        Loading
      </span>
    </div>
  )
}

export default function App() {
  const { route, query } = useRoute()
  return (
    <TooltipProvider>
      {route.area === "sim" ? (
        <Suspense fallback={<Loading />}>
          <SimApp page={route.page} />
        </Suspense>
      ) : (
        <LearnApp route={route} query={query} />
      )}
    </TooltipProvider>
  )
}
