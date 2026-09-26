import { PauseIcon, PlayIcon, RotateCcwIcon } from "lucide-react"
import { useEffect } from "react"

import { ThemeToggle } from "@/components/theme-toggle"
import { Button } from "@/components/ui/button"
import { Tabs, TabsList, TabsTrigger } from "@/components/ui/tabs"
import { cn } from "@/lib/utils"
import { controller, useSimSnapshot } from "@/sim/controller"

const SPEEDS = [0.25, 1, 4]

export function AppHeader() {
  const snap = useSimSnapshot()

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.code !== "Space") return
      const tag = (document.activeElement?.tagName ?? "").toUpperCase()
      if (["INPUT", "SELECT", "BUTTON", "TEXTAREA"].includes(tag) || document.activeElement?.getAttribute("role")) return
      e.preventDefault()
      controller.toggle()
    }
    window.addEventListener("keydown", onKey)
    return () => window.removeEventListener("keydown", onKey)
  }, [])

  return (
    <header className="flex flex-wrap items-center justify-between gap-4 pb-1">
      <div>
        <div className="flex items-center gap-3">
          <h1 className="text-2xl font-bold tracking-tight">Switchyard</h1>
          <span
            className={cn(
              "inline-flex h-6 items-center gap-2 rounded-full border bg-card px-2.5 text-xs font-medium",
              !snap.running && "text-muted-foreground",
            )}
          >
            <span className="relative flex size-2">
              {snap.running && <span className="absolute inline-flex size-full animate-ping rounded-full bg-success opacity-60" />}
              <span className={cn("relative inline-flex size-2 rounded-full", snap.running ? "bg-success" : "bg-muted-foreground")} />
            </span>
            {snap.running ? "Live" : "Paused"}
          </span>
        </div>
        <p className="mt-0.5 text-sm text-muted-foreground">A load balancer in front of real-sized pods.</p>
      </div>
      <div className="flex flex-wrap items-center gap-2">
        <Tabs value={String(snap.speed)} onValueChange={(v) => controller.setSpeed(Number(v))}>
          <TabsList aria-label="Simulation speed">
            {SPEEDS.map((s) => (
              <TabsTrigger key={s} value={String(s)} className="px-3 tabular-nums">
                {s}×
              </TabsTrigger>
            ))}
          </TabsList>
        </Tabs>
        <Button variant="outline" onClick={() => controller.restart()}>
          <RotateCcwIcon />
          Restart
        </Button>
        <Button className="min-w-24" onClick={() => controller.toggle()} aria-pressed={snap.running}>
          {snap.running ? <PauseIcon /> : <PlayIcon />}
          {snap.running ? "Pause" : "Play"}
        </Button>
        <ThemeToggle />
      </div>
    </header>
  )
}
