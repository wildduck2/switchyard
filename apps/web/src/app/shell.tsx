import { CodeXmlIcon, PanelRightCloseIcon, PanelRightOpenIcon } from "lucide-react"
import { Suspense, useEffect, useLayoutEffect, useRef, useState } from "react"
import { useDefaultLayout } from "react-resizable-panels"

import { type Route, setQuery } from "@/app/router"
import { ThemeToggle } from "@/app/theme-toggle"
import { useKeptPlace } from "@/app/kept-place"
import { objectsOnly } from "@/lib/stored"
import { Button } from "@/ui/button"
import { ResizableHandle, ResizablePanel, ResizablePanelGroup } from "@/ui/resizable"
import { SidebarInset, SidebarProvider, SidebarTrigger } from "@/ui/sidebar"
import { getCourse } from "@/content"
import type { SandboxReq } from "@switchyard/kit/protocol"
import { runner, useRunner } from "@/sandbox/runner-client"
import { linkPairing } from "@/sandbox/runner-url"
import { PairOffer } from "@/sandbox/pair-offer"
import { editorTarget, openEditor } from "@/sandbox/editor"
import { sandboxReady } from "@/sandbox/runner-state"
import { lessonSandboxHref } from "@/sandbox/setup"
import { CatalogPage } from "@/pages/catalog"
import { NotFound } from "@/pages/not-found"
import { CoursePage, ExamPage, LessonPage, ModulePage, ProgressPage, ResourcesPage, ReviewPage, SandboxPage, prefetchPages } from "@/app/pages"
import { StateBadge } from "@/blocks/state-badge"
import { useSandboxStatus } from "@/sandbox/sandbox-status"
import { TerminalDock } from "@/sandbox/terminal-dock"
import { AppSidebar } from "@/app/sidebar"
import { Crumbs } from "@/app/crumbs"
import { SearchButton, SearchPalette } from "@/app/search-palette"
import { ShortcutsDialog, useShortcuts } from "@/app/shortcuts"

const TERM_KEY = "switchyard.terminal"

/** the dock's width beside the page, kept in this browser as the learner drags it */
const DOCK_LAYOUT = objectsOnly()
const DOCKED = ["content", "terminal"]
const UNDOCKED = ["content"]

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

function savePref(open: boolean) {
  try {
    localStorage.setItem(TERM_KEY, open ? "open" : "closed")
  } catch {
    /* ignore */
  }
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
    savePref(v)
  }
  // "Run" on a code block, and opening the editor, open the dock
  useEffect(() => {
    const on = () => {
      setPref(true)
      savePref(true)
    }
    window.addEventListener("switchyard:terminal", on)
    window.addEventListener("switchyard:editor", on)
    return () => {
      window.removeEventListener("switchyard:terminal", on)
      window.removeEventListener("switchyard:editor", on)
    }
  }, [])
  return [open, set] as const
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
      return <SandboxPage query={query} />
    case "progress":
      return <ProgressPage />
    case "review":
      return <ReviewPage />
    case "resources":
      return <ResourcesPage courseId={route.course} query={query} />
    default:
      return <NotFound />
  }
}

export function AppShell({ route, query }: { route: Route; query: URLSearchParams }) {
  const req = routeSandbox(route)
  const [open, setOpen] = useTerminalOpen(req)
  const sb = useSandboxStatus()
  const editorReady = useRunner((s) => sandboxReady(s) && !!s.sandbox.editor)
  const desktop = useMedia("(min-width: 1024px)")
  const scroller = useRef<HTMLDivElement>(null)
  const [searching, setSearching] = useState(false)
  const [helping, setHelping] = useState(false)
  const routeKey = JSON.stringify(route)
  // pages without a sandbox have no terminal; the sandbox page has one too, in the dock like everywhere else
  const terminal = req !== null
  // the sandbox page says what the sandbox is doing itself, so its dock keeps to the terminal
  const guide = route.page !== "sandbox"
  const showDock = open && terminal
  const docked = showDock && desktop
  const layout = useDefaultLayout({ id: "switchyard.dock", panelIds: docked ? DOCKED : UNDOCKED, storage: DOCK_LAYOUT, onlySaveAfterUserInteractions: true })
  useShortcuts({ search: () => setSearching(true), help: () => setHelping(true), terminal: terminal ? () => setOpen(!open) : undefined })
  // "Run" types into the shell the page's lesson names, with the dock open or not
  const shell = req?.shell
  useEffect(() => runner.setShell(shell), [shell])

  // #/sandbox?pair=TOKEN&runner=URL pairs this browser with the runner, once the learner says yes
  // to one on another machine
  useEffect(() => {
    if (query.get("pair")) {
      const p = linkPairing(query)
      if (p) runner.offer(p)
      // the code leaves the address; a lesson's sandbox and the way back stay
      setQuery({ pair: null, port: null, runner: null })
    }
  }, [query])

  // ?path=/home/learner/lab/app.tsx opens the editor on that path, so a link can put whoever
  // follows it straight on what they are meant to work on. A path whose last part has no
  // extension, or that ends in a slash, is a folder to open; anything else is a file, opened on
  // top of the folder the editor already has. It waits for the editor, so a link that arrives
  // before the sandbox is up still lands; the address is cleared once it has, and VS Code
  // restores its own tabs from there on.
  useEffect(() => {
    const path = query.get("path")
    if (!path || !editorReady) return
    const { folder, file } = editorTarget(path)
    openEditor(folder, file)
    setQuery({ path: null })
  }, [query, editorReady])

  useEffect(() => {
    const t = setTimeout(prefetchPages, 1500)
    return () => clearTimeout(t)
  }, [])

  // before the new page is painted, so it never shows for a frame at the old page's scroll
  // biome-ignore lint/correctness/useExhaustiveDependencies: scroll to the top whenever the route changes
  useLayoutEffect(() => {
    scroller.current?.scrollTo({ top: 0 })
  }, [routeKey])
  // a reload goes back to the place on the page
  useKeptPlace(scroller, routeKey)

  const content = (
    <div ref={scroller} tabIndex={-1} className="h-full overflow-y-auto overscroll-contain outline-none">
      {/* a new page replaces the last at once: fading it in from nothing blinks the whole view */}
      <div key={routeKey}>
        <Suspense fallback={null}>
          <Page route={route} query={query} />
        </Suspense>
      </div>
    </div>
  )

  return (
    <SidebarProvider>
      {/* the hash holds the route, so this moves focus rather than linking to an id */}
      <button
        type="button"
        onClick={() => scroller.current?.focus()}
        className="fixed start-3 top-3 z-50 -translate-y-16 rounded-md border bg-background px-3 py-2 text-sm shadow-md transition-transform focus:translate-y-0"
      >
        Skip to content
      </button>
      <AppSidebar route={route} />
      <SidebarInset className="h-svh min-w-0 overflow-hidden">
        <header className="flex h-14 shrink-0 items-center gap-3 border-b bg-background/80 px-3 backdrop-blur md:px-4">
          <SidebarTrigger className="-ms-1" />
          <div className="h-4 w-px bg-border" />
          <Crumbs route={route} />
          <div className="ms-auto flex items-center gap-1">
            <SearchButton onClick={() => setSearching(true)} />
            {/* the sandbox page and the open terminal already show the status */}
            {route.page !== "sandbox" && !showDock && (
              <Button
                variant="nothing"
                className="hidden h-auto rounded-full p-0 hover:opacity-80 sm:inline-flex"
                onClick={() => (window.location.hash = lessonSandboxHref(req, window.location.hash.split("?")[0]))}
              >
                <StateBadge tone={sb.tone}>{sb.label}</StateBadge>
              </Button>
            )}
            {terminal && editorReady && (
              <Button variant="ghost" size="icon" onClick={() => openEditor()} aria-label="Open the editor">
                <CodeXmlIcon />
              </Button>
            )}
            {terminal && (
              <Button
                variant="ghost"
                size="icon"
                onClick={() => setOpen(!open)}
                aria-label={open ? "Hide the terminal" : "Show the terminal"}
                aria-pressed={open}
              >
                {open ? <PanelRightCloseIcon /> : <PanelRightOpenIcon />}
              </Button>
            )}
            <ThemeToggle />
          </div>
        </header>
        <div className="relative min-h-0 flex-1">
          {/* the page keeps its place in the group whether the dock is beside it or not, so opening
              and closing the dock never draws the page again: its scroll and what was typed stay */}
          <ResizablePanelGroup orientation="horizontal" defaultLayout={layout.defaultLayout} onLayoutChanged={layout.onLayoutChanged}>
            <ResizablePanel id="content" minSize="40" defaultSize="60">
              {content}
            </ResizablePanel>
            {docked && (
              <>
                <ResizableHandle withHandle />
                <ResizablePanel id="terminal" minSize="24" defaultSize="40" maxSize="60">
                  <TerminalDock onClose={() => setOpen(false)} req={req} guide={guide} />
                </ResizablePanel>
              </>
            )}
          </ResizablePanelGroup>
          {showDock && !desktop && (
            <div className="absolute inset-x-0 bottom-0 z-20 h-[55%] border-t shadow-2xl animate-in slide-in-from-bottom-4">
              <TerminalDock onClose={() => setOpen(false)} req={req} guide={guide} />
            </div>
          )}
        </div>
      </SidebarInset>
      <SearchPalette open={searching} onOpenChange={setSearching} />
      <ShortcutsDialog open={helping} onOpenChange={setHelping} />
      <PairOffer />
    </SidebarProvider>
  )
}
