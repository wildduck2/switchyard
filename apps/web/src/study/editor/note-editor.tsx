import type { Content } from "@tiptap/core"
import { EditorContent, useEditor } from "@tiptap/react"
import * as React from "react"

import { excerptFromDoc } from "../notes/excerpt"
import "./editor.css"
import { studyExtensions } from "./extensions"
import { StudyToolbar } from "./toolbar"

const DEBOUNCE_MS = 250

/**
 * The rich-text note editor. `value` is the stored TipTap JSON (or null for a blank note)
 * and is read once at mount, so the container gives it a `key` per note to reload on a switch.
 * `onChange` is debounced; a pending write is flushed when the editor unmounts, so the last
 * keystroke before a lesson change or a close is never dropped.
 */
export default function NoteEditor({ value, onChange }: { value: unknown; onChange: (json: unknown, text: string) => void }) {
  const onChangeRef = React.useRef(onChange)
  onChangeRef.current = onChange

  const pending = React.useRef<{ json: unknown; text: string } | null>(null)
  const timer = React.useRef<ReturnType<typeof setTimeout> | null>(null)

  const flush = React.useCallback(() => {
    if (timer.current) {
      clearTimeout(timer.current)
      timer.current = null
    }
    if (pending.current) {
      onChangeRef.current(pending.current.json, pending.current.text)
      pending.current = null
    }
  }, [])

  const editor = useEditor({
    extensions: studyExtensions,
    content: (value ?? null) as Content,
    editorProps: {
      attributes: {
        class: "prose-study min-h-40 max-h-[50vh] overflow-y-auto px-3 py-2 text-sm outline-none",
        role: "textbox",
        "aria-multiline": "true",
        "aria-label": "Note",
      },
    },
    onUpdate: ({ editor: e }) => {
      const json = e.getJSON()
      pending.current = { json, text: excerptFromDoc(json) }
      if (timer.current) clearTimeout(timer.current)
      timer.current = setTimeout(flush, DEBOUNCE_MS)
    },
  })

  React.useEffect(() => () => flush(), [flush])

  return (
    <div className="flex min-h-0 flex-col">
      <StudyToolbar editor={editor} />
      {editor ? <EditorContent editor={editor} /> : null}
    </div>
  )
}
