import {
  BookOpenTextIcon,
  CompassIcon,
  CornerDownLeftIcon,
  FileCheck2Icon,
  GraduationCapIcon,
  LayersIcon,
  LockIcon,
  type LucideIcon,
  SearchIcon,
} from "lucide-react"
import { useEffect, useMemo, useRef, useState } from "react"

import { cn } from "@/lib/utils"
import { Button } from "@/ui/button"
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "@/ui/dialog"
import { courses, getCourse } from "@/content"
import { useProgress } from "@/progress/store"
import { examLocked, lessonLocked } from "@/progress/gating"
import { CourseIcon } from "@/blocks/course-icon"
import { type SearchEntry, type SearchKind, search, searchIndex } from "./search"
import { mac } from "./shortcuts"

const ICONS: Record<SearchKind, LucideIcon> = {
  page: CompassIcon,
  course: GraduationCapIcon,
  module: LayersIcon,
  lesson: BookOpenTextIcon,
  exam: FileCheck2Icon,
}

const index = searchIndex(courses)

/**
 * Whether an entry points at something the course has not opened yet.
 *
 * Locked lessons stay in the index — being able to find out whether the course covers overlay
 * networks should not depend on having got there — but a result that opens a page saying "locked"
 * should say so before it is chosen, not after.
 */
function useIsLocked() {
  const s = useProgress((st) => st)
  return (e: SearchEntry) => {
    const at = e.at
    if (!at) return false
    const course = getCourse(at.course)
    if (!course) return false
    if (at.lesson) return lessonLocked(course, at.module, at.lesson, s)
    const m = course.modules.find((x) => x.id === at.module)
    return m ? examLocked(course, m, s) : false
  }
}

export function SearchButton({ onClick }: { onClick: () => void }) {
  return (
    <Button variant="outline" size="sm" onClick={onClick} aria-label="Search" className="gap-2 text-muted-foreground lg:w-52 lg:justify-start">
      <SearchIcon />
      <span className="hidden lg:inline">Search</span>
      <kbd className="ms-auto hidden rounded border bg-muted px-1.5 font-mono text-[10px] lg:inline">{mac ? "⌘K" : "Ctrl K"}</kbd>
    </Button>
  )
}

export function SearchPalette({ open, onOpenChange }: { open: boolean; onOpenChange: (open: boolean) => void }) {
  const [query, setQuery] = useState("")
  const [active, setActive] = useState(0)
  const last = useProgress((s) => s.last)
  const isLocked = useIsLocked()
  // with nothing typed, the lesson you were on comes first — unless the course has since shut it,
  // in which case offering it as "Continue" would be an invitation to a page that refuses
  const visited = query.trim() ? undefined : index.find((e) => e.kind === "lesson" && e.href === `#/learn/${last}`)
  const canResume = !!visited && !isLocked(visited)
  const results = useMemo(() => {
    const found = search(index, query)
    const resume = canResume ? visited : undefined
    return resume ? [{ ...resume, context: `Continue · ${resume.context}` }, ...found.filter((e) => e.href !== resume.href)] : found
  }, [query, visited, canResume])
  const list = useRef<HTMLDivElement>(null)

  // keep the highlighted row in view while moving with the arrow keys
  useEffect(() => {
    list.current?.querySelector(`[data-index="${active}"]`)?.scrollIntoView({ block: "nearest" })
  }, [active])

  const close = (o: boolean) => {
    onOpenChange(o)
    if (!o) {
      setQuery("")
      setActive(0)
    }
  }
  const go = (href: string) => {
    close(false)
    window.location.hash = href
  }
  const onKeyDown = (e: React.KeyboardEvent) => {
    if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      e.preventDefault()
      const step = e.key === "ArrowDown" ? 1 : -1
      setActive((a) => (a + step + results.length) % Math.max(1, results.length))
    } else if (e.key === "Enter" && results[active]) {
      e.preventDefault()
      go(results[active].href)
    }
  }

  return (
    <Dialog open={open} onOpenChange={close}>
      <DialogContent>
        <DialogTitle className="sr-only">Search</DialogTitle>
        <DialogDescription className="sr-only">Type to filter, move with the arrow keys and press Enter to open.</DialogDescription>
        <div className="flex items-center gap-2 border-b px-4">
          <SearchIcon className="size-4 shrink-0 text-muted-foreground" />
          <input
            autoFocus
            value={query}
            onChange={(e) => {
              setQuery(e.target.value)
              setActive(0)
            }}
            onKeyDown={onKeyDown}
            placeholder="Search lessons, modules and pages"
            role="combobox"
            aria-expanded
            aria-controls="search-results"
            aria-autocomplete="list"
            aria-activedescendant={results[active] ? `search-${active}` : undefined}
            className="h-12 min-w-0 flex-1 bg-transparent text-sm outline-none placeholder:text-muted-foreground"
          />
          <kbd className="hidden rounded border bg-muted px-1.5 font-mono text-[10px] text-muted-foreground sm:inline">Esc</kbd>
        </div>
        {results.length ? (
          <div ref={list} id="search-results" role="listbox" aria-label="Results" className="overflow-y-auto overscroll-contain p-2">
            {results.map((r, i) => {
              const locked = isLocked(r)
              const Icon = locked ? LockIcon : ICONS[r.kind]
              return (
                // biome-ignore lint/a11y/useKeyWithClickEvents: the combobox input handles the keys
                <div
                  key={r.href}
                  tabIndex={-1}
                  id={`search-${i}`}
                  role="option"
                  aria-selected={i === active}
                  data-index={i}
                  onMouseMove={() => setActive(i)}
                  onClick={() => go(r.href)}
                  className={cn("flex cursor-pointer items-center gap-3 rounded-lg px-3 py-2", i === active && "bg-accent")}
                >
                  {r.icon && !locked ? (
                    <CourseIcon icon={r.icon} className="text-muted-foreground" />
                  ) : (
                    <Icon className="size-4 shrink-0 text-muted-foreground" />
                  )}
                  <span className="min-w-0 flex-1">
                    <span className={cn("block truncate text-sm", locked && "text-muted-foreground")}>{r.title}</span>
                    <span className="block truncate text-xs text-muted-foreground">{locked ? `${r.context} · not open yet` : r.context}</span>
                  </span>
                  {i === active && <CornerDownLeftIcon className="size-3.5 shrink-0 text-muted-foreground" />}
                </div>
              )
            })}
          </div>
        ) : (
          <p className="px-4 py-10 text-center text-sm text-muted-foreground">Nothing matches “{query.trim()}”.</p>
        )}
        <p className="hidden border-t px-4 py-2 text-xs text-muted-foreground sm:block">
          <kbd className="font-mono">↑↓</kbd> to move, <kbd className="font-mono">↵</kbd> to open. Outside search, <kbd className="font-mono">?</kbd> lists
          every shortcut.
        </p>
      </DialogContent>
    </Dialog>
  )
}
