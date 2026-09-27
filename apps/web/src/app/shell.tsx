import { PanelRightCloseIcon, PanelRightOpenIcon } from "lucide-react"
import { Fragment, useEffect, useRef, useState } from "react"

import { clearQuery, type Route } from "@/app/router"
import { ThemeToggle } from "@/app/theme-toggle"
import { cn } from "@/lib/utils"
import { Breadcrumb, BreadcrumbItem, BreadcrumbLink, BreadcrumbList, BreadcrumbPage, BreadcrumbSeparator } from "@/ui/breadcrumb"
import { Button } from "@/ui/button"
import { ResizableHandle, ResizablePanel, ResizablePanelGroup } from "@/ui/resizable"
import { SidebarInset, SidebarProvider, SidebarTrigger } from "@/ui/sidebar"
import { getCourse, moduleNumber } from "@/content"
import { DEFAULT_RUNNER_PORT, type SandboxReq } from "@switchyard/kit/protocol"
import { runner } from "@/sandbox/runner-client"
import { CoursePage } from "@/pages/course"
import { ExamPage } from "@/pages/exam"
import { CatalogPage } from "@/pages/catalog"
import { LessonPage } from "@/pages/lesson"
import { ModulePage } from "@/pages/module"
import { NotFound } from "@/pages/not-found"
import { ProgressPage } from "@/pages/progress"
import { ResourcesPage } from "@/pages/resources"
import { SandboxPage } from "@/pages/sandbox"
import { StatusDot, useSandbox } from "@/sandbox/sandbox-status"
import { TerminalDock } from "@/sandbox/terminal-dock"
import { AppSidebar } from "@/app/sidebar"

const TERM_KEY = "switchyard.terminal"

function useMedia(q: string) {
  const [m, setM] = useState(() => window.matchMedia(q).matches)
  useEffect(() => {
    const mq = window.matchMedia(q)
    const on = () => setM(mq.matches)
    mq.addEventListener("change", on)
    return () => mq.removeEventListener("change", on)
  }, [q])
  return m
}

/** what the page needs from the sandbox: null = nothing, so no terminal; undefined = the page does not say */
function routeSandbox(route: Route): SandboxReq | null | undefined {
  if (route.page !== "lesson" && route.page !== "exam") return undefined
  const m = getCourse(route.course)?.modules.find((x) => x.id === route.module)
  if (!m) return undefined
  return route.page === "exam" ? m.sandbox : m.lessons.find((l) => l.id === route.lesson)?.sandbox
}

function useTerminalOpen(req: SandboxReq | null | undefined) {
  const [pref, setPref] = useState<boolean | null>(() => {
    try {
      const v = localStorage.getItem(TERM_KEY)
      return v === null ? null : v === "open"
    } catch {
      return null
    }
  })
  const wide = useMedia("(min-width: 1180px)")
  const open = pref ?? (!!req && wide)
  const set = (v: boolean) => {
    setPref(v)
    try {
      localStorage.setItem(TERM_KEY, v ? "open" : "closed")
    } catch {
      /* ignore */
    }
  }
  useEffect(() => {
    const on = () => set(true)
    window.addEventListener("switchyard:terminal", on)
    return () => window.removeEventListener("switchyard:terminal", on)
  }, [])
  return [open, set] as const
}

function Crumbs({ route }: { route: Route }) {
  const items: { label: string; href?: string }[] = []
  if (route.page === "catalog") items.push({ label: "Home" })
  if (route.page === "sandbox") items.push({ label: "Sandbox" })
  if (route.page === "progress") items.push({ label: "Progress" })
  if (route.page === "resources") items.push({ label: "Resources" })
  if ("course" in route) {
    const c = getCourse(route.course)
    items.push({ label: c?.title ?? route.course, href: route.page === "course" ? undefined : `#/learn/${route.course}` })
    if ("module" in route && c) {
      const m = c.modules.find((x) => x.id === route.module)
      items.push({ label: `Module ${moduleNumber(c, route.module)}${m ? `: ${m.title}` : ""}`, href: route.page === "module" ? undefined : `#/learn/${c.id}/${route.module}` })
      if (route.page === "lesson") items.push({ label: m?.lessons.find((l) => l.id === route.lesson)?.title ?? route.lesson })
      if (route.page === "exam") items.push({ label: "Exam" })
    }
  }
  return (
    <Breadcrumb className="min-w-0">
      <BreadcrumbList className="flex-nowrap">
        {items.map((it, i) => (
          <Fragment key={i}>
            {i > 0 && <BreadcrumbSeparator className="hidden md:block" />}
            <BreadcrumbItem className={cn("min-w-0", i < items.length - 1 && "hidden md:inline-flex")}>
              {it.href ? (
                <BreadcrumbLink href={it.href} className="truncate">
                  {it.label}
                </BreadcrumbLink>
              ) : (
                <BreadcrumbPage className="truncate">{it.label}</BreadcrumbPage>
              )}
            </BreadcrumbItem>
          </Fragment>
        ))}
      </BreadcrumbList>
    </Breadcrumb>
  )
}

function Page({ route, query }: { route: Route; query: URLSearchParams }) {
  switch (route.page) {
    case "catalog":
      return <CatalogPage />
    case "course":
      return <CoursePage courseId={route.course} />
    case "module":
      return <ModulePage courseId={route.course} moduleId={route.module} />
    case "lesson":
      return <LessonPage courseId={route.course} moduleId={route.module} lessonId={route.lesson} />
    case "exam":
      return <ExamPage courseId={route.course} moduleId={route.module} />
    case "sandbox":
      return <SandboxPage />
    case "progress":
      return <ProgressPage />
    case "resources":
      return <ResourcesPage query={query} />
    default:
      return <NotFound />
  }
}

export function AppShell({ route, query }: { route: Route; query: URLSearchParams }) {
  const req = routeSandbox(route)
  const [open, setOpen] = useTerminalOpen(req)
  const sb = useSandbox()
  const desktop = useMedia("(min-width: 1024px)")
  const scroller = useRef<HTMLDivElement>(null)
  const routeKey = JSON.stringify(route)
  // the sandbox page has its own terminal, and pages without a sandbox have none
  const terminal = route.page !== "sandbox" && req !== null
  const showDock = open && terminal

  // #/sandbox?pair=TOKEN pairs this browser with the runner
  useEffect(() => {
    const pair = query.get("pair")
    if (pair) {
      runner.pair(pair, Number(query.get("port")) || DEFAULT_RUNNER_PORT)
      clearQuery()
    }
  }, [query])

  useEffect(() => {
    scroller.current?.scrollTo({ top: 0 })
  }, [routeKey])

  const content = (
    <div ref={scroller} className="h-full overflow-y-auto overscroll-contain">
      <div key={routeKey} className="animate-in fade-in-0 duration-300">
        <Page route={route} query={query} />
      </div>
    </div>
  )

  return (
    <SidebarProvider>
      <AppSidebar route={route} />
      <SidebarInset className="h-svh min-w-0 overflow-hidden">
        <header className="flex h-14 shrink-0 items-center gap-3 border-b bg-background/80 px-3 backdrop-blur md:px-4">
          <SidebarTrigger className="-ms-1" />
          <div className="h-4 w-px bg-border" />
          <Crumbs route={route} />
          <div className="ms-auto flex items-center gap-1">
            <Button variant="ghost" size="sm" className="hidden gap-2 text-xs sm:inline-flex" onClick={() => (window.location.hash = "#/sandbox")}>
              <StatusDot tone={sb.tone} />
              {sb.label}
            </Button>
            {terminal && (
              <Button variant="ghost" size="icon" onClick={() => setOpen(!open)} aria-label={open ? "Hide the terminal" : "Show the terminal"} aria-pressed={open}>
                {open ? <PanelRightCloseIcon /> : <PanelRightOpenIcon />}
              </Button>
            )}
            <ThemeToggle />
          </div>
        </header>
        <div className="relative min-h-0 flex-1">
          {showDock && desktop ? (
            <ResizablePanelGroup orientation="horizontal">
              <ResizablePanel id="content" minSize="40" defaultSize="60">
                {content}
              </ResizablePanel>
              <ResizableHandle withHandle />
              <ResizablePanel id="terminal" minSize="24" defaultSize="40" maxSize="60">
                <TerminalDock onClose={() => setOpen(false)} />
              </ResizablePanel>
            </ResizablePanelGroup>
          ) : (
            content
          )}
          {showDock && !desktop && (
            <div className="absolute inset-x-0 bottom-0 z-20 h-[55%] border-t shadow-2xl animate-in slide-in-from-bottom-4">
              <TerminalDock onClose={() => setOpen(false)} />
            </div>
          )}
        </div>
      </SidebarInset>
    </SidebarProvider>
  )
}
