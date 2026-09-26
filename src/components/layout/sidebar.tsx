import { clock } from "@/components/common"
import { cn } from "@/lib/utils"
import { useSimSnapshot } from "@/sim/controller"
import { PAGES, type PageId } from "./pages"

function Logo() {
  return (
    <svg viewBox="0 0 32 32" className="size-8 shrink-0" aria-hidden>
      <rect width="32" height="32" rx="8" className="fill-primary" />
      <circle cx="10" cy="16" r="3.5" className="fill-primary-foreground" />
      <path d="M13.5 16H17M17 16l5-6M17 16h5M17 16l5 6" className="stroke-primary-foreground" strokeWidth="2" strokeLinecap="round" fill="none" />
    </svg>
  )
}

export function Sidebar({ page, onNavigate }: { page: PageId; onNavigate: (p: PageId) => void }) {
  const snap = useSimSnapshot()
  const readyNodes = snap.nodes.filter((n) => n.ready).length
  return (
    <aside className="sticky top-0 hidden h-svh w-60 shrink-0 flex-col border-r bg-card md:flex">
      <div className="flex items-center gap-3 px-4 pt-5 pb-4">
        <Logo />
        <div className="min-w-0">
          <div className="text-[15px] leading-tight font-semibold tracking-tight">Switchyard</div>
          <div className="truncate text-xs text-muted-foreground">prod · eu-central-1</div>
        </div>
      </div>
      <nav className="flex flex-col gap-0.5 px-3 py-2" aria-label="Pages">
        <div className="px-2 pb-1.5 text-xs font-medium text-muted-foreground">Platform</div>
        {PAGES.map((p) => {
          const active = p.id === page
          const badge =
            p.id === "deployments" && snap.rollout && (snap.rollout.state === "progressing" || snap.rollout.state === "analyzing" || snap.rollout.state === "paused")
              ? "live"
              : p.id === "cluster" && (snap.downZones.length || readyNodes < snap.nodes.length)
                ? "!"
                : null
          return (
            <a
              key={p.id}
              href={`#/${p.id}`}
              onClick={(e) => {
                e.preventDefault()
                onNavigate(p.id)
              }}
              aria-current={active ? "page" : undefined}
              className={cn(
                "flex h-9 items-center gap-2.5 rounded-md px-2 text-sm font-medium text-muted-foreground transition-colors hover:bg-accent hover:text-foreground",
                active && "bg-accent text-foreground",
              )}
            >
              <p.icon className="size-4" />
              <span className="flex-1">{p.label}</span>
              {badge === "live" && <span className="size-1.5 animate-pulse rounded-full bg-warning" />}
              {badge === "!" && <span className="size-1.5 rounded-full bg-destructive" />}
            </a>
          )
        })}
      </nav>
      <div className="mt-auto flex flex-col gap-3 border-t p-4 text-xs">
        <div className="flex items-center justify-between">
          <span className="inline-flex items-center gap-2 font-medium">
            <span className="relative flex size-2">
              {snap.running && <span className="absolute inline-flex size-full animate-ping rounded-full bg-success opacity-60" />}
              <span className={cn("relative inline-flex size-2 rounded-full", snap.running ? "bg-success" : "bg-muted-foreground")} />
            </span>
            {snap.running ? "Live" : "Paused"}
          </span>
          <span className="font-mono text-muted-foreground tabular-nums">{clock(snap.t)}</span>
        </div>
        <div className="grid grid-cols-3 gap-2 text-center">
          <div className="rounded-md bg-muted px-1 py-1.5">
            <div className="font-semibold tabular-nums">
              {readyNodes}/{snap.nodes.length}
            </div>
            <div className="text-muted-foreground">nodes</div>
          </div>
          <div className="rounded-md bg-muted px-1 py-1.5">
            <div className="font-semibold tabular-nums">
              {snap.ready}/{snap.desired}
            </div>
            <div className="text-muted-foreground">pods</div>
          </div>
          <div className="rounded-md bg-muted px-1 py-1.5">
            <div className="font-semibold tabular-nums">${snap.costPerHour.toFixed(2)}</div>
            <div className="text-muted-foreground">per h</div>
          </div>
        </div>
      </div>
    </aside>
  )
}
