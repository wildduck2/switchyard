/**
 * Counterpart to `createLiveMarkdownRule` for the *other* way content enters
 * the editor: `content` prop / `setContent`, which parses a markdown string
 * via tiptap-markdown's own markdown-it instance rather than going through
 * any InputRule. Left alone, that parser renders `**text**` to plain
 * `<strong>text</strong>` (delimiters stripped, the standard markdown-it
 * behavior) and ProseMirror's normal `parseHTML()` then produces a bare
 * "bold" mark with no literal delimiter text-inconsistent with what
 * live-typing produces, and silently losing the formatting entirely once
 * `getMarkdown()` re-serializes it, since the bold mark's own serialize no
 * longer contributes a wrapper (see bold-mark.ts).
 *
 * `parse.updateDOM` (a tiptap-markdown hook, called on the rendered HTML
 * element before it's fed into the editor's schema parser) lets us
 * post-process that HTML directly: wrap each matched tag's text with the
 * same delimiter spans the input rule produces, so both paths converge on
 * identical document structure.
 */
export function createLiveMarkdownParseHook(tag: string, delimiter: string) {
  return (element: HTMLElement) => {
    for (const el of Array.from(element.querySelectorAll(tag))) {
      const open = element.ownerDocument.createElement('span')
      open.setAttribute('data-markdown-delimiter', '')
      open.textContent = delimiter
      const close = open.cloneNode(true) as HTMLElement
      el.prepend(open)
      el.append(close)
    }
  }
}
