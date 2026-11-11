import { ActivityIcon, GraduationCapIcon, HomeIcon, type LucideIcon, RotateCcwIcon, TerminalIcon } from "lucide-react"
import { Suspense, useEffect, useState } from "react"

import { Mark, Wordmark } from "@/app/brand"
import { ProgressPage, ReviewPage, SandboxPage } from "@/app/pages"
import { type Route, setQuery } from "@/app/router"
import { SearchButton, SearchPalette } from "@/app/search-palette"
import { ShortcutsDialog, useShortcuts } from "@/app/shortcuts"
import { ThemeToggle } from "@/app/theme-toggle"
import { PAGE } from "@/blocks/page"
import { cn } from "@/lib/utils"
import { CatalogPage, goToCourses, useCoursesInView } from "@/pages/catalog"
import { PairOffer } from "@/sandbox/pair-offer"
import { runner } from "@/sandbox/runner-client"
import { linkPairing } from "@/sandbox/runner-url"

function NavLink({
  icon: Icon,
  children,
  href,
  onClick,
  active,
}: {
  icon: LucideIcon
  children: React.ReactNode
  href?: string
  onClick?: () => void
  active?: boolean
}) {
  const cls = cn(
    "flex items-center gap-1.5 rounded-md px-3 py-1.5 text-sm font-medium transition-colors",
    active ? "bg-muted text-foreground" : "text-muted-foreground hover:bg-muted hover:text-foreground",
  )
  return href ? (
    <a href={href} className={cls} aria-current={active ? "page" : undefined}>
      <Icon className="size-4" />
      {children}
    </a>
  ) : (
    <button type="button" onClick={onClick} className={cls}>
      <Icon className="size-4" />
      {children}
    </button>
  )
}

/** the landing's top bar: the wordmark, a few line-icon links, the app's own search and the theme switch */
function LandingNav({ page, onSearch }: { page: Route["page"]; onSearch: () => void }) {
  // on the home page, "Home" is lit above the grid and "Courses" once the grid scrolls into view
  const onCourses = useCoursesInView()
  return (
    <header className="sticky top-0 z-40 border-b bg-background/80 backdrop-blur">
      <div className={cn(PAGE, "flex h-16 items-center justify-between gap-4")}>
        <a href="#/" className="group flex items-center gap-2" aria-label="Switchyard home">
          <Mark live className="size-7 transition-transform duration-300 group-hover:scale-110" />
          <Wordmark className="text-xl" />
        </a>

        <nav aria-label="Primary" className="hidden items-center gap-1 md:flex">
          <NavLink icon={HomeIcon} href="#/" active={page === "catalog" && !onCourses}>
            Home
          </NavLink>
          <NavLink icon={GraduationCapIcon} onClick={goToCourses} active={page === "catalog" && onCourses}>
            Courses
          </NavLink>
          <NavLink icon={TerminalIcon} href="#/sandbox" active={page === "sandbox"}>
            Sandbox
          </NavLink>
          <NavLink icon={ActivityIcon} href="#/progress" active={page === "progress"}>
            Progress
          </NavLink>
          <NavLink icon={RotateCcwIcon} href="#/review" active={page === "review"}>
            Review
          </NavLink>
        </nav>

        <div className="flex items-center gap-1">
          <SearchButton onClick={onSearch} />
          <ThemeToggle size="icon-sm" />
        </div>
      </div>
    </header>
  )
}

/** the top-level pages share the home frame: pick the one the route names */
function LandingPage({ route, query }: { route: Route; query: URLSearchParams }) {
  switch (route.page) {
    case "sandbox":
      return <SandboxPage query={query} />
    case "progress":
      return <ProgressPage />
    case "review":
      return <ReviewPage />
    default:
      return <CatalogPage />
  }
}

function LandingFooter() {
  return (
    <footer className="border-t">
      <div className={cn(PAGE, "flex flex-col items-center justify-between gap-3 py-8 text-sm text-muted-foreground sm:flex-row")}>
        <div className="flex items-center gap-2 text-foreground">
          <Mark live className="size-5" />
          <Wordmark />
        </div>
        <p>Learn by doing. Graded on a real machine.</p>
      </div>
    </footer>
  )
}

/**
 * The frame for every top-level page: the catalog, the sandbox, progress and review. A top bar
 * instead of the sidebar, so they read like the front of the app rather than a chapter of it. The
 * sidebar comes back the moment you step into a course.
 */
export function LandingShell({ route, query }: { route: Route; query: URLSearchParams }) {
  const [searching, setSearching] = useState(false)
  const [helping, setHelping] = useState(false)
  useShortcuts({ search: () => setSearching(true), help: () => setHelping(true) })

  // #/sandbox?pair=TOKEN&runner=URL pairs this browser with a runner on another machine, once the
  // learner says yes to the offer below. The sandbox page lives here now, so the link is handled here.
  useEffect(() => {
    if (query.get("pair")) {
      const p = linkPairing(query)
      if (p) runner.offer(p)
      setQuery({ pair: null, port: null, runner: null })
    }
  }, [query])

  return (
    <div className="landing flex min-h-svh flex-col bg-background text-foreground">
      <LandingNav page={route.page} onSearch={() => setSearching(true)} />
      <main className="flex flex-1 flex-col">
        <Suspense fallback={null}>
          <LandingPage route={route} query={query} />
        </Suspense>
      </main>
      <LandingFooter />
      <SearchPalette open={searching} onOpenChange={setSearching} />
      <ShortcutsDialog open={helping} onOpenChange={setHelping} />
      <PairOffer />
    </div>
  )
}
