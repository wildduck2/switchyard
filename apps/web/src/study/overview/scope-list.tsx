import { Bookmark, Highlighter, NotebookPen } from "lucide-react"

import { href } from "@/app/router"
import { getCourse } from "@/content"
import { useStudy } from "../store"

interface LessonRow {
  module: string
  lesson: string
  title: string
  excerpt: string
  notes: number
  highlights: number
  bookmarks: number
}

/** go to a lesson; the popup follows the route into lesson mode and shows that lesson's note */
function go(course: string, module: string, lesson: string) {
  window.location.hash = href({ page: "lesson", course, module, lesson })
}

function Counts({ notes, highlights, bookmarks }: { notes: number; highlights: number; bookmarks: number }) {
  return (
    <span className="flex shrink-0 items-center gap-2 text-muted-foreground text-xs">
      {notes > 0 && (
        <span className="inline-flex items-center gap-0.5">
          <NotebookPen className="size-3" aria-hidden /> {notes}
        </span>
      )}
      {highlights > 0 && (
        <span className="inline-flex items-center gap-0.5">
          <Highlighter className="size-3" aria-hidden /> {highlights}
        </span>
      )}
      {bookmarks > 0 && (
        <span className="inline-flex items-center gap-0.5">
          <Bookmark className="size-3" aria-hidden /> {bookmarks}
        </span>
      )}
    </span>
  )
}

/**
 * The lessons in a course (optionally one module) that have any study items, in content order,
 * grouped under their module. Each row jumps to the lesson. Reused by scope pages and the overview
 * drill-in.
 */
export function ScopeList({ course, module }: { course: string; module?: string }) {
  const byLesson = useStudy((s) => s.notes.byLesson)
  const highlights = useStudy((s) => s.highlights)
  const bookmarks = useStudy((s) => s.bookmarks)
  const c = getCourse(course)

  const groups = (c?.modules ?? [])
    .filter((m) => !module || m.id === module)
    .map((m) => {
      const rows: LessonRow[] = []
      for (const l of m.lessons) {
        const key = `${course}/${m.id}/${l.id}`
        const note = byLesson[key]
        const hl = highlights[key]?.length ?? 0
        const bm = bookmarks.filter((b) => b.course === course && b.module === m.id && b.lesson === l.id).length
        if (!note && hl === 0 && bm === 0) continue
        rows.push({ module: m.id, lesson: l.id, title: l.title, excerpt: note?.text ?? "", notes: note ? 1 : 0, highlights: hl, bookmarks: bm })
      }
      return { module: m, rows }
    })
    .filter((g) => g.rows.length > 0)

  if (groups.length === 0) {
    return <div className="px-3 py-8 text-center text-muted-foreground text-sm">Nothing saved here yet.</div>
  }

  return (
    <div className="min-h-0 flex-1 space-y-3 overflow-auto p-2">
      {groups.map((g) => (
        <div key={g.module.id}>
          {!module && <div className="px-2 pb-1 font-medium text-muted-foreground text-xs uppercase tracking-wide">{g.module.title}</div>}
          <ul className="space-y-0.5">
            {g.rows.map((r) => (
              <li key={r.lesson}>
                <button
                  type="button"
                  onClick={() => go(course, r.module, r.lesson)}
                  className="flex w-full flex-col gap-0.5 rounded-md px-2 py-1.5 text-left transition-colors hover:bg-accent"
                >
                  <span className="flex items-center justify-between gap-2">
                    <span className="truncate text-foreground text-sm">{r.title}</span>
                    <Counts notes={r.notes} highlights={r.highlights} bookmarks={r.bookmarks} />
                  </span>
                  {r.excerpt && <span className="truncate text-muted-foreground text-xs">{r.excerpt}</span>}
                </button>
              </li>
            ))}
          </ul>
        </div>
      ))}
    </div>
  )
}
