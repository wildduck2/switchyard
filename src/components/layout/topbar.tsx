import { PauseIcon, PlayIcon, RotateCcwIcon } from "lucide-react"
import { useEffect } from "react"

import { ThemeToggle } from "@/components/theme-toggle"
import { Button } from "@/components/ui/button"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { Tabs, TabsList, TabsTrigger } from "@/components/ui/tabs"
import { cn } from "@/lib/utils"
import { controller, useSimSnapshot } from "@/sim/controller"
import { SCENARIOS } from "@/sim/scenarios"
import { PAGES, type PageId } from "./pages"

const SPEEDS = [0.25, 1, 4]

export function TopBar({ page, onNavigate }: { page: PageId; onNavigate: (p: PageId) => void }) {
  const snap = useSimSnapshot()
  const meta = PAGES.find((p) => p.id === page)!

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.code !== "Space") return
      const el = document.activeElement
      const tag = (el?.tagName ?? "").toUpperCase()
      if (["INPUT", "SELECT", "BUTTON", "TEXTAREA", "A"].includes(tag) || el?.getAttribute("role")) return
      e.preventDefault()
      controller.toggle()
    }
    window.addEventListener("keydown", onKey)
    return () => window.removeEventListener("keydown", onKey)
  }, [])

  return (
    <header className="sticky top-0 z-20 border-b bg-page/85 backdrop-blur supports-[backdrop-filter]:bg-page/70">
      <div className="mx-auto flex max-w-[1400px] flex-wrap items-center justify-between gap-3 px-4 py-3 md:px-6">
        <div className="min-w-0">
          <h1 className="text-lg leading-tight font-semibold tracking-tight">{meta.label}</h1>
          <p className="hidden text-sm text-muted-foreground sm:block">{meta.blurb}</p>
        </div>
        <div className="flex flex-wrap items-center gap-2">
          <Select value={snap.scenario} onValueChange={(v) => controller.applyScenario(v)}>
            <SelectTrigger className="w-60" aria-label="Scenario">
              <span className="text-muted-foreground">Scenario</span>
              <SelectValue />
            </SelectTrigger>
            <SelectContent align="end">
              {SCENARIOS.map((s) => (
                <SelectItem key={s.id} value={s.id}>
                  {s.label}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
          <Tabs value={String(snap.speed)} onValueChange={(v) => controller.setSpeed(Number(v))}>
            <TabsList aria-label="Simulation speed">
              {SPEEDS.map((s) => (
                <TabsTrigger key={s} value={String(s)} className="px-2.5 tabular-nums">
                  {s}×
                </TabsTrigger>
              ))}
            </TabsList>
          </Tabs>
          <Button variant="outline" size="icon" onClick={() => controller.restart()} aria-label="Restart scenario">
            <RotateCcwIcon />
          </Button>
          <Button className="min-w-24" onClick={() => controller.toggle()} aria-pressed={snap.running}>
            {snap.running ? <PauseIcon /> : <PlayIcon />}
            {snap.running ? "Pause" : "Play"}
          </Button>
          <ThemeToggle />
        </div>
      </div>
      <nav className="flex gap-1 overflow-x-auto px-3 pb-2 md:hidden" aria-label="Pages">
        {PAGES.map((p) => (
          <button
            key={p.id}
            type="button"
            onClick={() => onNavigate(p.id)}
            className={cn(
              "inline-flex h-8 shrink-0 items-center gap-1.5 rounded-md px-2.5 text-sm font-medium text-muted-foreground",
              p.id === page && "bg-accent text-foreground",
            )}
          >
            <p.icon className="size-4" />
            {p.label}
          </button>
        ))}
      </nav>
    </header>
  )
}
