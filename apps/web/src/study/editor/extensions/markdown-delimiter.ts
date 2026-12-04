import type { DOMOutputSpec } from "@tiptap/pm/model"

/** Muted, non-editable delimiter glyph shown around a mark's styled content - reset against every mark's own styling (bold/italic/underline/strike) since the same span gets nested inside any of them. */
function delimiterSpan(delimiter: string): DOMOutputSpec {
  return [
    "span",
    {
      "data-slot": "markdown-delimiter",
      contenteditable: "false",
      class: "select-none font-normal text-muted not-italic no-underline",
    },
    delimiter,
  ]
}

/**
 * Prefix-only variant for block-level constructs with no closing delimiter
 * (e.g. `> ` on a blockquote). Only survivor of a two-delimiter sibling
 * (`withMarkdownDelimiter`) that spoiler-mark.ts used to use: that approach
 *-static `toDOM` delimiter text inserted fresh every time `renderHTML`
 * runs-breaks the moment the mark's range gets split across multiple
 * ProseMirror text-node runs (which happens whenever it combines with any
 * other mark that carries its own delimiter's `markdownDelimiter` mark),
 * since renderHTML runs once per run, not once per mark instance, and
 * re-inserts the delimiter each time. Spoiler is on the same real-delimiter-
 * text-plus-`SlateLeafDecorations` approach as bold/italic/underline/strike/
 * code now, for that reason-prefix-only constructs like blockquote don't
 * have a symmetric close delimiter to worry about the same way, so this one
 * usage is fine as-is.
 */
export function withMarkdownPrefix(tag: string, attrs: Record<string, unknown>, prefix: string): DOMOutputSpec {
  return [tag, attrs, delimiterSpan(prefix), ["span", { "data-slot": "markdown-content" }, 0]]
}
