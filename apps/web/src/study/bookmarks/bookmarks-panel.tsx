import { BookmarkPlus, Check, Pencil, Trash2, X } from "lucide-react"
import * as React from "react"

import { href } from "@/app/router"
import type { StudyContext } from "../context"
import { type Bookmark, study, useStudy } from "../store"
import { courseTitle, lessonTitle } from "../titles"
import { captureAnchor, scrollToAnchor } from "./anchor"

/** navigate to the bookmark's lesson (if not already there) and scroll its heading into view */
function jump(b: Bookmark) {
  const target = href({ page: "lesson", course: b.course, module: b.module, lesson: b.lesson })
  if (window.location.hash !== target) window.location.hash = target
  scrollToAnchor(b.anchorId)
}

function BookmarkRow({ bookmark }: { bookmark: Bookmark }) {
  const [editing, setEditing] = React.useState(false)
  const [draft, setDraft] = React.useState(bookmark.label)
  const inputRef = React.useRef<HTMLInputElement>(null)

  // when the rename field opens, focus it and select its text so a retype is one action
  React.useEffect(() => {
    if (editing) {
      inputRef.current?.focus()
      inputRef.current?.select()
    }
  }, [editing])

  const save = () => {
    const label = draft.trim()
    if (label) study.setBookmarkLabel(bookmark.id, label)
    else setDraft(bookmark.label)
    setEditing(false)
  }

  if (editing) {
    return (
      <li className="flex items-center gap-1 rounded-md px-2 py-1.5">
        <input
          ref={inputRef}
          value={draft}
          onChange={(e) => setDraft(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === "Enter") save()
            if (e.key === "Escape") {
              setDraft(bookmark.label)
              setEditing(false)
            }
          }}
          className="min-w-0 flex-1 rounded border border-border bg-background px-2 py-1 text-sm outline-none focus:border-ring"
        />
        <button
          type="button"
          onClick={save}
          aria-label="Save bookmark name"
          className="inline-flex size-7 items-center justify-center rounded-md text-muted-foreground hover:bg-accent hover:text-foreground"
        >
          <Check className="size-3.5" aria-hidden />
        </button>
        <button
          type="button"
          onClick={() => {
            setDraft(bookmark.label)
            setEditing(false)
          }}
          aria-label="Cancel rename"
          className="inline-flex size-7 items-center justify-center rounded-md text-muted-foreground hover:bg-accent hover:text-foreground"
        >
          <X className="size-3.5" aria-hidden />
        </button>
      </li>
    )
  }

  return (
    <li className="group flex items-center gap-1 rounded-md px-2 py-1.5 hover:bg-accent">
      <button type="button" onClick={() => jump(bookmark)} className="flex min-w-0 flex-1 flex-col text-left">
        <span className="truncate text-foreground text-sm">{bookmark.label}</span>
        <span className="truncate text-muted-foreground text-xs">
          {courseTitle(bookmark.course)} · {lessonTitle(bookmark.course, bookmark.module, bookmark.lesson)}
        </span>
      </button>
      <button
        type="button"
        onClick={() => setEditing(true)}
        aria-label="Rename bookmark"
        className="inline-flex size-7 items-center justify-center rounded-md text-muted-foreground opacity-0 transition-opacity hover:bg-background hover:text-foreground focus:opacity-100 group-hover:opacity-100"
      >
        <Pencil className="size-3.5" aria-hidden />
      </button>
      <button
        type="button"
        onClick={() => study.deleteBookmark(bookmark.id)}
        aria-label="Delete bookmark"
        className="inline-flex size-7 items-center justify-center rounded-md text-muted-foreground opacity-0 transition-opacity hover:bg-background hover:text-foreground focus:opacity-100 group-hover:opacity-100"
      >
        <Trash2 className="size-3.5" aria-hidden />
      </button>
    </li>
  )
}

/** The Bookmarks tab: capture the current spot on a lesson, and list every saved bookmark. */
export default function BookmarksPanel({ context }: { context: StudyContext }) {
  const bookmarks = useStudy((s) => s.bookmarks)

  const add = () => {
    if (context.mode !== "lesson") return
    const { anchorId, label } = captureAnchor()
    study.addBookmark({
      course: context.course,
      module: context.module,
      lesson: context.lesson,
      anchorId,
      label: label || lessonTitle(context.course, context.module, context.lesson),
    })
  }

  return (
    <div className="flex min-h-0 flex-1 flex-col">
      {context.mode === "lesson" && (
        <div className="border-border/60 border-b p-2">
          <button
            type="button"
            onClick={add}
            className="flex w-full items-center justify-center gap-2 rounded-md border border-border border-dashed py-2 text-muted-foreground text-sm transition-colors hover:bg-accent hover:text-foreground"
          >
            <BookmarkPlus className="size-4" aria-hidden />
            Bookmark this spot
          </button>
        </div>
      )}
      {bookmarks.length === 0 ? (
        <div className="px-3 py-8 text-center text-muted-foreground text-sm">
          No bookmarks yet.
          {context.mode !== "lesson" && " Open a lesson to bookmark a spot."}
        </div>
      ) : (
        <ul className="min-h-0 flex-1 space-y-0.5 overflow-auto p-2">
          {bookmarks.map((b) => (
            <BookmarkRow key={b.id} bookmark={b} />
          ))}
        </ul>
      )}
    </div>
  )
}
