import { Mark, mergeAttributes } from "@tiptap/core"

/**
 * Tags the literal delimiter characters (`**`, `*`, `~~`, `` ` ``) of a
 * live-typed markdown run so they stay real, editable text-ordinary
 * Backspace removes them one character at a time, same as any other text,
 * instead of consuming/hiding them the way a stock tiptap `markInputRule`
 * would-and so `slate-leaf-decorations.ts` can tell delimiter leaves
 * apart from content leaves when computing its flat leaf spans. Purely
 * structural: the muted-color styling itself comes from the leaf
 * decoration's own class (`syntax-before`/`syntax-after`), not from this
 * mark's own `renderHTML`.
 *
 * Contributes nothing of its own to `getMarkdown()` output (`open`/`close`
 * are empty)-correctness there comes entirely from whichever formatting
 * mark (bold/italic/strike/code, see bold-mark.ts etc.) wraps the same
 * range, via that mark's own `escape: false`: it lets the delimiter
 * characters-already present, verbatim, in the text-pass through
 * unescaped instead of being backslash-escaped as stray punctuation. This
 * mark also declares `escape: false` itself, since which of the two
 * co-occurring marks prosemirror-markdown treats as "innermost" (the one
 * whose `escape` flag actually gets consulted) depends on schema mark rank,
 * not registration order-both must agree to make that non-fragile.
 *
 * `inclusive: false`, same reason as every mark that stacks with this one
 * (bold-mark.ts etc.): typing right after a closing delimiter shouldn't
 * inherit *this* mark either, or the newly-typed character would carry an
 * orphaned `markdownDelimiter` mark with no real delimiter text under it.
 */
export const MarkdownDelimiterMark = Mark.create({
  name: "markdownDelimiter",
  inclusive: false,

  parseHTML() {
    return [{ tag: "span[data-markdown-delimiter]" }]
  },

  renderHTML({ HTMLAttributes }) {
    return ["span", mergeAttributes(HTMLAttributes, { "data-markdown-delimiter": "" }), 0]
  },

  addStorage() {
    return {
      markdown: { serialize: { open: "", close: "", escape: false, mixable: true, expelEnclosingWhitespace: true } },
    }
  },
})
