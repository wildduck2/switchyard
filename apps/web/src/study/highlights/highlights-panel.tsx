import { MessageSquareText, Trash2 } from "lucide-react"
import { useState } from "react"

import { cn } from "@/lib/utils"
import { href } from "@/app/router"
import type { StudyContext } from "../context"
import { type Highlight, study, useStudy } from "../store"
import { courseTitle, lessonTitle } from "../titles"

const SWATCH: Record<string, string> = {
  yellow: "bg-yellow-300",
  green: "bg-green-300",
  blue: "bg-blue-300",
  pink: "bg-pink-300",
}

/** scroll a painted highlight into view, retrying while the lesson's prose mounts after a route change */
function scrollToMark(id: string, tries = 30) {
  const el = document.querySelector(`mark[data-hl="${CSS.escape(id)}"]`)
  if (el) {
    el.scrollIntoView({ block: "center", behavior: "smooth" })
    return
  }
  if (tries > 0) setTimeout(() => scrollToMark(id, tries - 1), 60)
}

interface Group {
  key: string
  course: string
  module: string
  lesson: string
  items: Highlight[]
}

function HighlightRow({ group, highlight }: { group: Group; highlight: Highlight }) {
  const [editing, setEditing] = useState(false)
  const jump = () => {
    const target = href({ page: "lesson", course: group.course, module: group.module, lesson: group.lesson })
    if (window.location.hash !== target) window.location.hash = target
    scrollToMark(highlight.id)
  }
  return (
    <li className="group rounded-md px-2 py-1.5 hover:bg-accent">
      <div className="flex items-start gap-2">
        <span className={`mt-1 size-3 shrink-0 rounded-full ring-1 ring-black/10 dark:ring-white/20 ${SWATCH[highlight.color] ?? "bg-muted"}`} aria-hidden />
        <button type="button" onClick={jump} className="min-w-0 flex-1 text-left">
          <span className="line-clamp-2 text-foreground text-sm">{highlight.quote}</span>
          {highlight.note && !editing && <span className="mt-0.5 line-clamp-3 block text-muted-foreground text-xs">{highlight.note}</span>}
        </button>
        <button
          type="button"
          onClick={() => setEditing((e) => !e)}
          aria-label={highlight.note ? "Edit comment" : "Add comment"}
          className={cn(
            "inline-flex size-7 shrink-0 items-center justify-center rounded-md transition-opacity hover:bg-background hover:text-foreground",
            highlight.note ? "text-foreground" : "text-muted-foreground opacity-0 focus:opacity-100 group-hover:opacity-100",
          )}
        >
          <MessageSquareText className="size-3.5" aria-hidden />
        </button>
        <button
          type="button"
          onClick={() => study.deleteHighlight(group.key, highlight.id)}
          aria-label="Delete highlight"
          className="inline-flex size-7 shrink-0 items-center justify-center rounded-md text-muted-foreground opacity-0 transition-opacity hover:bg-background hover:text-foreground focus:opacity-100 group-hover:opacity-100"
        >
          <Trash2 className="size-3.5" aria-hidden />
        </button>
      </div>
      {editing && (
        <textarea
          // biome-ignore lint/a11y/noAutofocus: opened on an explicit click, so focusing the field is expected
          autoFocus
          defaultValue={highlight.note ?? ""}
          onBlur={(e) => {
            study.setHighlightNote(group.key, highlight.id, e.target.value)
            setEditing(false)
          }}
          placeholder="Add a comment…"
          rows={2}
          className="mt-1.5 w-full resize-none rounded-md border border-border bg-background px-2 py-1.5 text-sm outline-none focus:ring-2 focus:ring-ring"
        />
      )}
    </li>
  )
}

/**
 * The Highlights tab: every saved highlight, grouped by lesson, newest group first. A row jumps to
 * the lesson and scrolls to the mark. An orphan (its quote no longer in the lesson) still shows here
 * -- it just has nothing to scroll to -- which is the point: highlights are never guessed back onto
 * changed prose, only listed.
 */
export default function HighlightsPanel({ context }: { context: StudyContext }) {
  const highlights = useStudy((s) => s.highlights)
  const currentKey = context.mode === "lesson" ? context.lessonKey : null

  const groups: Group[] = Object.entries(highlights)
    .filter(([, items]) => items.length > 0)
    .map(([key, items]) => {
      const [course, module, lesson] = key.split("/")
      return { key, course, module, lesson, items }
    })
    // the lesson you are on first, so its highlights are right there
    .sort((a, b) => (a.key === currentKey ? -1 : b.key === currentKey ? 1 : 0))

  if (groups.length === 0) {
    return <div className="px-3 py-8 text-center text-muted-foreground text-sm">No highlights yet. Select text in a lesson to highlight it.</div>
  }

  return (
    <div className="min-h-0 flex-1 space-y-3 overflow-auto p-2">
      {groups.map((g) => (
        <div key={g.key}>
          <div className="px-2 pb-1 font-medium text-muted-foreground text-xs">
            {courseTitle(g.course)} · {lessonTitle(g.course, g.module, g.lesson)}
          </div>
          <ul className="space-y-0.5">
            {g.items.map((h) => (
              <HighlightRow key={h.id} group={g} highlight={h} />
            ))}
          </ul>
        </div>
      ))}
    </div>
  )
}
