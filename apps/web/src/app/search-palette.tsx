import * as DialogPrimitive from "@gentleduck/primitives/dialog"
import { BookOpenTextIcon, CompassIcon, CornerDownLeftIcon, FileCheck2Icon, GraduationCapIcon, LayersIcon, type LucideIcon, SearchIcon } from "lucide-react"
import { useEffect, useMemo, useRef, useState } from "react"

import { cn } from "@/lib/utils"
import { Button } from "@/ui/button"
import { courses } from "@/content"
import { useProgress } from "@/progress/store"
import { type SearchKind, search, searchIndex } from "./search"

const ICONS: Record<SearchKind, LucideIcon> = {
  page: CompassIcon,
  course: GraduationCapIcon,
  module: LayersIcon,
  lesson: BookOpenTextIcon,
  exam: FileCheck2Icon,
}

const index = searchIndex(courses)
const mac = typeof navigator !== "undefined" && /Mac|iPhone|iPad/.test(navigator.userAgent)

const editable = (t: EventTarget | null) =>
  t instanceof HTMLElement && (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName) || !!t.closest(".xterm"))

/** ⌘K or Ctrl+K anywhere, or / outside a text field, opens the palette */
export function useSearchShortcut(open: () => void) {
  useEffect(() => {
    const on = (e: KeyboardEvent) => {
      if ((e.key === "k" && (e.metaKey || e.ctrlKey)) || (e.key === "/" && !e.metaKey && !e.ctrlKey && !e.altKey && !editable(e.target))) {
        e.preventDefault()
        open()
      }
    }
    window.addEventListener("keydown", on)
    return () => window.removeEventListener("keydown", on)
  }, [open])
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
  const results = useMemo(() => {
    const found = search(index, query)
    // with nothing typed, the lesson you were on comes first
    const resume = !query.trim() && index.find((e) => e.kind === "lesson" && e.href === `#/learn/${last}`)
    return resume ? [{ ...resume, context: `Continue · ${resume.context}` }, ...found.filter((e) => e.href !== resume.href)] : found
  }, [query, last])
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
    <DialogPrimitive.Root open={open} onOpenChange={close}>
      <DialogPrimitive.Portal>
        <DialogPrimitive.Overlay className="fixed inset-0 z-50 bg-black/40 backdrop-blur-[1px] data-[state=open]:animate-in data-[state=open]:fade-in-0" />
        <DialogPrimitive.Content className="fixed inset-x-3 top-[10vh] z-50 mx-auto flex max-h-[70vh] max-w-xl flex-col overflow-hidden rounded-xl border bg-popover text-popover-foreground shadow-2xl outline-none data-[state=open]:animate-in data-[state=open]:fade-in-0 data-[state=open]:zoom-in-95">
          <DialogPrimitive.Title className="sr-only">Search</DialogPrimitive.Title>
          <DialogPrimitive.Description className="sr-only">Type to filter, move with the arrow keys and press Enter to open.</DialogPrimitive.Description>
          <div className="flex items-center gap-2 border-b px-4">
            <SearchIcon className="size-4 shrink-0 text-muted-foreground" />
            <input
              // biome-ignore lint/a11y/noAutofocus: the palette exists to be typed into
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
                const Icon = ICONS[r.kind]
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
                    <Icon className="size-4 shrink-0 text-muted-foreground" />
                    <span className="min-w-0 flex-1">
                      <span className="block truncate text-sm">{r.title}</span>
                      <span className="block truncate text-xs text-muted-foreground">{r.context}</span>
                    </span>
                    {i === active && <CornerDownLeftIcon className="size-3.5 shrink-0 text-muted-foreground" />}
                  </div>
                )
              })}
            </div>
          ) : (
            <p className="px-4 py-10 text-center text-sm text-muted-foreground">Nothing matches “{query.trim()}”.</p>
          )}
        </DialogPrimitive.Content>
      </DialogPrimitive.Portal>
    </DialogPrimitive.Root>
  )
}
