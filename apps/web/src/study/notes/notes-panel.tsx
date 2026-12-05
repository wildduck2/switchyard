import * as React from "react"

import type { StudyContext } from "../context"
import OverviewPanel from "../overview/overview-panel"
import { ScopeList } from "../overview/scope-list"
import { study, useStudy } from "../store"
import { isEmptyDoc } from "./excerpt"

const NoteEditor = React.lazy(() => import("../editor/note-editor"))

function EditorLoading() {
  return <div className="px-3 py-6 text-center text-muted-foreground text-sm">Loading editor…</div>
}

/** The lesson's note, reloaded whenever the lesson changes (the key). An emptied note is deleted. */
function LessonNote({ lessonKey }: { lessonKey: string }) {
  const note = useStudy((s) => s.notes.byLesson[lessonKey] ?? null)
  return (
    <React.Suspense fallback={<EditorLoading />}>
      <NoteEditor
        key={lessonKey}
        value={note?.json ?? null}
        onChange={(json, text) => (isEmptyDoc(json) ? study.deleteNote(lessonKey) : study.setNote(lessonKey, json, text))}
      />
    </React.Suspense>
  )
}

/** The single global note, edited from the overview's "General note" card. */
function GlobalNote() {
  const note = useStudy((s) => s.notes.global)
  return (
    <React.Suspense fallback={<EditorLoading />}>
      <NoteEditor key="global" value={note?.json ?? null} onChange={(json, text) => study.setGlobalNote(json, text)} />
    </React.Suspense>
  )
}

/**
 * The Notes tab, context-aware: a lesson's own note as the editor; a course or module page as a
 * list of its noted lessons; a general page as the overview cards (with the general note inside).
 */
export default function NotesPanel({ context }: { context: StudyContext }) {
  if (context.mode === "lesson") return <LessonNote lessonKey={context.lessonKey} />
  if (context.mode === "scope") return <ScopeList course={context.course} module={context.module} />
  return <OverviewPanel generalNote={<GlobalNote />} />
}
