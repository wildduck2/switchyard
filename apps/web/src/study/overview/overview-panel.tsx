import { ChevronLeft, ChevronRight, NotebookPen } from "lucide-react"
import * as React from "react"
import type { ReactNode } from "react"

import { CourseIcon } from "@/blocks/course-icon"
import { getCourse } from "@/content"
import { useStudy } from "../store"
import { courseTitle, moduleTitle } from "../titles"
import { type CourseGroup, overviewGroups } from "./groups"
import { ScopeList } from "./scope-list"

type Drill = { kind: "cards" } | { kind: "general" } | { kind: "module"; course: string; module: string }

function Counts({ group }: { group: CourseGroup["modules"][number]["counts"] }) {
  const parts = [
    group.notes > 0 && `${group.notes} note${group.notes > 1 ? "s" : ""}`,
    group.highlights > 0 && `${group.highlights} highlight${group.highlights > 1 ? "s" : ""}`,
    group.bookmarks > 0 && `${group.bookmarks} bookmark${group.bookmarks > 1 ? "s" : ""}`,
  ].filter(Boolean)
  return <span className="text-muted-foreground text-xs">{parts.join(" · ")}</span>
}

function BackBar({ onBack, title }: { onBack: () => void; title: string }) {
  return (
    <button
      type="button"
      onClick={onBack}
      className="flex w-full items-center gap-1 border-border/60 border-b px-2 py-2 text-left text-muted-foreground text-sm transition-colors hover:text-foreground"
    >
      <ChevronLeft className="size-4" aria-hidden />
      <span className="truncate font-medium text-foreground">{title}</span>
    </button>
  )
}

/**
 * The overview shown on general pages: a card for the general note, then the courses and modules
 * where the learner has saved anything, with counts. A card drills in -- the general note into its
 * editor, a module into its lesson list -- without changing the page's route.
 */
export default function OverviewPanel({ generalNote }: { generalNote: ReactNode }) {
  const [drill, setDrill] = React.useState<Drill>({ kind: "cards" })
  const global = useStudy((s) => s.notes.global)
  const notes = useStudy((s) => s.notes.byLesson)
  const highlights = useStudy((s) => s.highlights)
  const bookmarks = useStudy((s) => s.bookmarks)

  if (drill.kind === "general") {
    return (
      <div className="flex min-h-0 flex-1 flex-col">
        <BackBar onBack={() => setDrill({ kind: "cards" })} title="General note" />
        <div className="flex min-h-0 flex-1 flex-col overflow-hidden">{generalNote}</div>
      </div>
    )
  }
  if (drill.kind === "module") {
    return (
      <div className="flex min-h-0 flex-1 flex-col">
        <BackBar onBack={() => setDrill({ kind: "cards" })} title={`${courseTitle(drill.course)} · ${moduleTitle(drill.course, drill.module)}`} />
        <ScopeList course={drill.course} module={drill.module} />
      </div>
    )
  }

  const groups = overviewGroups({ notes: { byLesson: notes }, highlights, bookmarks }).sort(
    (a, b) => (getCourse(a.course)?.order ?? 999) - (getCourse(b.course)?.order ?? 999),
  )

  return (
    <div className="min-h-0 flex-1 space-y-3 overflow-auto p-2">
      <button
        type="button"
        onClick={() => setDrill({ kind: "general" })}
        className="flex w-full items-center gap-2 rounded-lg border border-border px-3 py-2 text-left transition-colors hover:bg-accent"
      >
        <NotebookPen className="size-4 shrink-0 text-muted-foreground" aria-hidden />
        <span className="flex min-w-0 flex-1 flex-col">
          <span className="text-foreground text-sm">General note</span>
          <span className="truncate text-muted-foreground text-xs">{global?.text || "A note that is not tied to any lesson"}</span>
        </span>
        <ChevronRight className="size-4 shrink-0 text-muted-foreground" aria-hidden />
      </button>

      {groups.length === 0 ? (
        <div className="px-1 py-6 text-center text-muted-foreground text-sm">Your notes, highlights and bookmarks across the courses show up here.</div>
      ) : (
        groups.map((cg) => (
          <div key={cg.course} className="space-y-1">
            <div className="flex items-center gap-2 px-1">
              {getCourse(cg.course) && <CourseIcon icon={getCourse(cg.course)?.icon ?? "code"} className="size-4" />}
              <span className="font-medium text-foreground text-sm">{courseTitle(cg.course)}</span>
            </div>
            <div className="space-y-0.5">
              {cg.modules.map((m) => (
                <button
                  key={m.module}
                  type="button"
                  onClick={() => setDrill({ kind: "module", course: m.course, module: m.module })}
                  className="flex w-full items-center gap-2 rounded-md px-2 py-1.5 text-left transition-colors hover:bg-accent"
                >
                  <span className="flex min-w-0 flex-1 flex-col">
                    <span className="truncate text-foreground text-sm">{moduleTitle(m.course, m.module)}</span>
                    <Counts group={m.counts} />
                  </span>
                  <ChevronRight className="size-4 shrink-0 text-muted-foreground" aria-hidden />
                </button>
              ))}
            </div>
          </div>
        ))
      )}
    </div>
  )
}
