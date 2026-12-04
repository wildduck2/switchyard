import Text from '@tiptap/extension-text'

type MarkdownState = { write: (s?: string) => void; out: string; atBlockStart: boolean }
type TextNode = { text?: string | null }

/**
 * prosemirror-markdown's default text serializer escapes a handful of
 * characters that only mean something at the *start* of a line-`-`/`*`
 * (bullet marker), `>` (blockquote), `1.` (ordered-list marker), and
 * `#`..`######` (ATX heading)-so a literal sentence that happens to start
 * with one of those doesn't turn into real markdown structure when the
 * message is re-parsed. That's still right for the list/blockquote markers
 * (this composer has no way to type "- " and mean a bullet, so a leading
 * "-" is always meant literally), but `#` no longer belongs on that list:
 * headings are now real, rendered markdown (see markdown-instance.ts), and
 * this composer has no live heading UX for typing one any other way
 * (`#` is already the channel-mention trigger, and StarterKit's `heading`
 * node stays off here)-so a literal `# text` a user types and sends
 * should come through as an actual heading, not get escaped to `\# text`.
 *
 * Reimplements prosemirror-markdown's `esc()` rather than calling
 * `state.esc()`/`state.text()` because those escape *all* start-of-line
 * patterns as one unit-there's no way to opt just one of them out from
 * the outside.
 */
function escapeMarkdownExceptHeading(str: string, startOfLine: boolean): string {
  let out = str.replace(/[`*\\~[\]_]/g, (m, i: number) =>
    m === '_' && i > 0 && i + 1 < str.length && /\w/.test(str[i - 1]) && /\w/.test(str[i + 1]) ? m : `\\${m}`,
  )
  if (startOfLine) {
    out = out.replace(/^(\+[ ]|[-*>])/, '\\$&').replace(/^(\s*\d+)\.\s/, '$1\\. ')
  }
  return out
}

export const TextNode = Text.extend({
  addStorage() {
    return {
      markdown: {
        serialize(state: MarkdownState, node: TextNode) {
          const text = (node.text ?? '').replace(/</g, '&lt;').replace(/>/g, '&gt;')
          const lines = text.split('\n')
          for (let i = 0; i < lines.length; i++) {
            state.write()
            state.out += escapeMarkdownExceptHeading(lines[i] ?? '', state.atBlockStart)
            if (i !== lines.length - 1) state.out += '\n'
          }
        },
        parse: {
          // handled by markdown-it
        },
      },
    }
  },
})
