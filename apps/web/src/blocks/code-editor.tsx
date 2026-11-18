import { defaultKeymap, history, historyKeymap, indentWithTab } from "@codemirror/commands"
import { rust } from "@codemirror/lang-rust"
import { yaml } from "@codemirror/lang-yaml"
import { bracketMatching, HighlightStyle, indentOnInput, type LanguageSupport, StreamLanguage, syntaxHighlighting } from "@codemirror/language"
import { c } from "@codemirror/legacy-modes/mode/clike"
import { dockerFile } from "@codemirror/legacy-modes/mode/dockerfile"
import { json } from "@codemirror/legacy-modes/mode/javascript"
import { python } from "@codemirror/legacy-modes/mode/python"
import { shell } from "@codemirror/legacy-modes/mode/shell"
import { toml } from "@codemirror/legacy-modes/mode/toml"
import { EditorState, type Extension } from "@codemirror/state"
import { drawSelection, EditorView, highlightActiveLine, highlightActiveLineGutter, keymap, lineNumbers, placeholder as ph } from "@codemirror/view"
import { tags as t } from "@lezer/highlight"
import { useEffect, useRef } from "react"

import { cn } from "@/lib/utils"

import { hcl } from "./hcl-mode"
import { rego } from "./rego"

export function language(lang: string): Extension {
  switch (lang) {
    case "dockerfile":
      return StreamLanguage.define(dockerFile)
    case "yaml":
    case "yml":
      return yaml() as LanguageSupport
    case "json":
      return StreamLanguage.define(json)
    case "python":
    case "py":
      return StreamLanguage.define(python)
    case "toml":
      return StreamLanguage.define(toml)
    case "hcl":
      return StreamLanguage.define(hcl)
    case "rego":
      return StreamLanguage.define(rego)
    case "rust":
    case "rs":
      return rust() as LanguageSupport
    case "c":
      return StreamLanguage.define(c)
    default: // sh, bash, shell and anything unknown
      return StreamLanguage.define(shell)
  }
}

/** colors come from CSS variables so the editor follows the theme */
const highlightStyle = HighlightStyle.define([
  { tag: [t.keyword, t.controlKeyword, t.operatorKeyword], color: "var(--chart-4)", fontWeight: "600" },
  { tag: [t.string, t.special(t.string)], color: "var(--chart-2)" },
  { tag: [t.comment, t.lineComment, t.blockComment], color: "var(--muted-foreground)", fontStyle: "italic" },
  { tag: [t.number, t.bool, t.null], color: "var(--chart-1)" },
  { tag: [t.variableName, t.propertyName, t.definition(t.variableName)], color: "var(--chart-3)" },
  { tag: [t.attributeName, t.typeName, t.tagName], color: "var(--chart-5)" },
])

const theme = EditorView.theme({
  "&": { fontSize: "13px", backgroundColor: "transparent", color: "var(--foreground)" },
  ".cm-content": { fontFamily: '"JetBrains Mono Variable", ui-monospace, monospace', padding: "10px 0", caretColor: "var(--foreground)" },
  ".cm-gutters": { backgroundColor: "transparent", color: "var(--muted-foreground)", border: "none", paddingInlineStart: "4px" },
  ".cm-activeLine": { backgroundColor: "color-mix(in oklab, var(--muted) 60%, transparent)" },
  ".cm-activeLineGutter": { backgroundColor: "transparent", color: "var(--foreground)" },
  "&.cm-focused": { outline: "none" },
  ".cm-selectionBackground, &.cm-focused .cm-selectionBackground, ::selection": {
    backgroundColor: "color-mix(in oklab, var(--ring) 35%, transparent) !important",
  },
  ".cm-cursor": { borderLeftColor: "var(--foreground)" },
  ".cm-placeholder": { color: "var(--muted-foreground)" },
})

export function CodeEditor({
  value,
  onChange,
  lang,
  readOnly,
  placeholder,
  minHeight = 160,
  className,
}: {
  value: string
  onChange?: (v: string) => void
  lang: string
  readOnly?: boolean
  placeholder?: string
  minHeight?: number
  className?: string
}) {
  const host = useRef<HTMLDivElement>(null)
  const view = useRef<EditorView | null>(null)
  const onChangeRef = useRef(onChange)
  onChangeRef.current = onChange

  // biome-ignore lint/correctness/useExhaustiveDependencies: the editor owns its document after mount; `value` changes are pushed below
  useEffect(() => {
    const parent = host.current
    if (!parent) return
    const v = new EditorView({
      parent,
      state: EditorState.create({
        doc: value,
        extensions: [
          lineNumbers(),
          highlightActiveLineGutter(),
          history(),
          drawSelection(),
          indentOnInput(),
          bracketMatching(),
          highlightActiveLine(),
          keymap.of([...defaultKeymap, ...historyKeymap, indentWithTab]),
          language(lang),
          syntaxHighlighting(highlightStyle),
          theme,
          EditorView.lineWrapping,
          EditorState.readOnly.of(!!readOnly),
          EditorView.editable.of(!readOnly),
          placeholder ? ph(placeholder) : [],
          EditorView.updateListener.of((u) => {
            if (u.docChanged) onChangeRef.current?.(u.state.doc.toString())
          }),
        ],
      }),
    })
    view.current = v
    return () => v.destroy()
  }, [lang, readOnly])

  useEffect(() => {
    const v = view.current
    if (v && v.state.doc.toString() !== value) v.dispatch({ changes: { from: 0, to: v.state.doc.length, insert: value } })
  }, [value])

  return <div ref={host} className={cn("overflow-hidden rounded-lg border bg-background", className)} style={{ minHeight }} />
}
