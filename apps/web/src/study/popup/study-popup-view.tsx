import { Bookmark, ChevronDown, GripVertical, Highlighter, NotebookPen } from "lucide-react"
import type { ComponentType, HTMLAttributes, ReactNode } from "react"

import { cn } from "@/lib/utils"
import type { StudyTab } from "../store"

const TABS: { id: StudyTab; label: string; Icon: ComponentType<{ className?: string }> }[] = [
  { id: "notes", label: "Notes", Icon: NotebookPen },
  { id: "highlights", label: "Highlights", Icon: Highlighter },
  { id: "bookmarks", label: "Bookmarks", Icon: Bookmark },
]

export interface StudyPopupViewProps {
  collapsed: boolean
  onToggle: () => void
  /** the open tab, and a callback to switch; the body for the active tab is passed as children */
  tab?: StudyTab
  onTab?: (tab: StudyTab) => void
  /** spread onto the drag handle so the container can start a drag from the pill or the header */
  handleProps?: HTMLAttributes<HTMLElement>
  children?: ReactNode
}

/**
 * The popup's chrome, with no behaviour of its own: a pill when collapsed, a labelled dialog with a
 * drag handle, a tab row and a body when open. The container owns position, drag, which tab is open,
 * and what goes in the body for that tab.
 */
export function StudyPopupView({ collapsed, onToggle, tab = "notes", onTab, handleProps, children }: StudyPopupViewProps) {
  if (collapsed) {
    return (
      <button
        type="button"
        {...handleProps}
        onClick={onToggle}
        aria-label="Open study notes"
        aria-expanded={false}
        className="flex touch-none cursor-grab select-none items-center gap-2 rounded-full border border-border bg-background/95 py-2 pr-4 pl-3 text-sm shadow-lg backdrop-blur transition-colors hover:bg-accent active:cursor-grabbing"
      >
        <NotebookPen className="size-4 text-muted-foreground" aria-hidden />
        <span className="font-medium">Study notes</span>
      </button>
    )
  }
  return (
    <section
      role="dialog"
      aria-label="Study notes"
      className="flex max-h-[70vh] w-[360px] max-w-[calc(100vw-2rem)] flex-col overflow-hidden rounded-xl border border-border bg-background/95 shadow-2xl backdrop-blur"
    >
      <header
        {...handleProps}
        data-drag-handle
        className={cn(
          "flex cursor-grab touch-none select-none items-center justify-between gap-2 border-border/60 border-b px-3 py-2 active:cursor-grabbing",
          handleProps?.className,
        )}
      >
        <div className="flex items-center gap-2 text-muted-foreground">
          <GripVertical className="size-4" aria-hidden />
          <span className="font-medium text-foreground text-sm">Study</span>
        </div>
        <button
          type="button"
          onClick={onToggle}
          aria-label="Collapse study notes"
          aria-expanded
          className="inline-flex size-7 items-center justify-center rounded-md text-muted-foreground transition-colors hover:bg-accent hover:text-foreground"
        >
          <ChevronDown className="size-4" aria-hidden />
        </button>
      </header>
      <div role="tablist" aria-label="Study sections" className="flex gap-1 border-border/60 border-b px-2 py-1.5">
        {TABS.map(({ id, label, Icon }) => (
          <button
            key={id}
            type="button"
            role="tab"
            aria-selected={tab === id}
            onClick={() => onTab?.(id)}
            className={cn(
              "inline-flex flex-1 items-center justify-center gap-1.5 rounded-md px-2 py-1 text-xs transition-colors",
              tab === id ? "bg-accent font-medium text-foreground" : "text-muted-foreground hover:bg-accent/60 hover:text-foreground",
            )}
          >
            <Icon className="size-3.5" aria-hidden />
            {label}
          </button>
        ))}
      </div>
      <div className="flex min-h-0 flex-1 flex-col overflow-hidden">{children}</div>
    </section>
  )
}
