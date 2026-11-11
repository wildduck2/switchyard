import { ActivityIcon, GraduationCapIcon, HomeIcon, type LucideIcon, TerminalIcon } from "lucide-react"
import { useState } from "react"

import { SearchButton, SearchPalette } from "@/app/search-palette"
import { ShortcutsDialog, useShortcuts } from "@/app/shortcuts"
import { ThemeToggle } from "@/app/theme-toggle"
import { PAGE } from "@/blocks/page"
import { cn } from "@/lib/utils"
import { CatalogPage, scrollToCourses } from "@/pages/catalog"

/** the rail-switch mark: two tracks branching to a pair of nodes, drawn in the current text colour */
function Mark({ className }: { className?: string }) {
  return (
    <svg
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={2}
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden
      className={cn("size-7 shrink-0", className)}
    >
      <path d="M3 18h7l5-6M3 12h4" />
      <path d="M14 6h7M14 6l-4 5" />
      <circle cx="20" cy="6" r="1.4" fill="currentColor" stroke="none" />
      <circle cx="20" cy="18" r="1.4" fill="currentColor" stroke="none" />
      <path d="M15 18h5" />
    </svg>
  )
}

/** the yellow full stop that turns the plain word into the mark */
function Wordmark({ className }: { className?: string }) {
  return (
    <span className={cn("font-display font-bold tracking-tight", className)}>
      Switchyard<span style={{ color: "var(--marker)" }}>.</span>
    </span>
  )
}

function NavLink({ icon: Icon, children, href, onClick }: { icon: LucideIcon; children: React.ReactNode; href?: string; onClick?: () => void }) {
  const cls =
    "flex items-center gap-1.5 rounded-md px-3 py-1.5 text-sm font-medium text-muted-foreground transition-colors hover:bg-muted hover:text-foreground"
  return href ? (
    <a href={href} className={cls}>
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
function LandingNav({ onSearch }: { onSearch: () => void }) {
  return (
    <header className="sticky top-0 z-40 border-b bg-background/80 backdrop-blur">
      <div className={cn(PAGE, "flex h-16 items-center justify-between gap-4")}>
        <a href="#/" className="flex items-center gap-2" aria-label="Switchyard home">
          <Mark className="size-7" />
          <Wordmark className="text-xl" />
        </a>

        <nav aria-label="Primary" className="hidden items-center gap-1 md:flex">
          <NavLink icon={HomeIcon} href="#/">
            Home
          </NavLink>
          <NavLink icon={GraduationCapIcon} onClick={scrollToCourses}>
            Courses
          </NavLink>
          <NavLink icon={TerminalIcon} href="#/sandbox">
            Sandbox
          </NavLink>
          <NavLink icon={ActivityIcon} href="#/progress">
            Progress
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

function LandingFooter() {
  return (
    <footer className="border-t">
      <div className={cn(PAGE, "flex flex-col items-center justify-between gap-3 py-8 text-sm text-muted-foreground sm:flex-row")}>
        <div className="flex items-center gap-2 text-foreground">
          <Mark className="size-5" />
          <Wordmark />
        </div>
        <p>Learn by doing. Graded on a real machine.</p>
      </div>
    </footer>
  )
}

/**
 * The home page's own frame: a top bar instead of the sidebar, so the landing reads like a front
 * door rather than a chapter of the app. Search and the keyboard shortcuts are the app's own; the
 * sidebar comes back the moment you step into a course.
 */
export function LandingShell() {
  const [searching, setSearching] = useState(false)
  const [helping, setHelping] = useState(false)
  useShortcuts({ search: () => setSearching(true), help: () => setHelping(true) })

  return (
    <div className="landing flex min-h-svh flex-col bg-background text-foreground">
      <LandingNav onSearch={() => setSearching(true)} />
      <main className="flex-1">
        <CatalogPage />
      </main>
      <LandingFooter />
      <SearchPalette open={searching} onOpenChange={setSearching} />
      <ShortcutsDialog open={helping} onOpenChange={setHelping} />
    </div>
  )
}
