import HardBreak from "@tiptap/extension-hard-break"
import { Plugin, PluginKey } from "@tiptap/pm/state"

type MarkdownState = { write: (s?: string) => void; inTable: boolean }
type MarksBearing = { type: unknown; marks: { type: { name: string } }[] }
type ParentNode = { childCount: number; child: (i: number) => MarksBearing }

const hasCodeFence = (node: MarksBearing) => node.marks.some((mark) => mark.type.name === "codeFence")

/**
 * Overrides `tiptap-markdown`'s own default `hardBreak` serializer
 * (`"\\\n"`, a CommonMark hard-line-break escape) for two cases where it
 * would otherwise corrupt a code fence:
 *
 * 1. A `hardBreak` carrying the `codeFence` mark itself (i.e. a line break
 *    typed *inside* a ` ```lang ... ``` ` fence, see code-fence-integrity.ts)
 *    writes a bare `"\n"` instead. Code-fence content is real text separated
 *    by real `hardBreak` nodes, the same structure any other multi-line
 *    message uses-left at the default, every line inside a fence would
 *    serialize with a stray `\` before its newline, corrupting the fenced
 *    content the moment `getMarkdown()` runs (and, on the wire, the moment
 *    the sent-message renderer's `markdown-it` fence tokenizer-which
 *    treats fence content as verbatim-reads that backslash back as
 *    literal code).
 *
 * 2. The *first* `hardBreak` right after a fence closes-not itself
 *    codeFence-marked, but its immediately preceding sibling is-also
 *    writes a bare `"\n"`. This one is subtler: the default `"\\\n"` escape
 *    puts its backslash *before* the newline, meaning that backslash lands
 *    on the closing fence's own source line (right after its `` ``` ``).
 *    CommonMark requires a closing fence's line to contain nothing but the
 *    backtick run and trailing whitespace-a stray `\` there disqualifies
 *    the line as a valid close entirely, so `markdown-it` (and any other
 *    CommonMark-compliant parser) reads the fence as *never closing*, and
 *    silently swallows everything after it-including further paragraphs
 *   -into one unterminated code block. A bare newline immediately after
 *    `` ``` `` keeps that line clean, so the fence still closes exactly
 *    where it visually does in the composer.
 *
 * The escape-writing branch below reproduces the upstream default exactly
 * (see `tiptap-markdown/src/extensions/nodes/hard-break.js`) rather than
 * calling into it, since this app has no table support (`state.inTable` is
 * always false here) and duplicating the one line actually used is simpler
 * than reaching into that package's internals to reuse it.
 */
let lastShiftEnterTime = 0

export const HardBreakNode = HardBreak.extend({
  // Override the parent's keyboard shortcuts to ONLY keep Mod-Enter.
  // Shift-Enter is handled exclusively by the ProseMirror plugin below
  // (addProseMirrorPlugins) to guarantee exactly one handler fires per
  // keypress - tiptap's keymap layer can sometimes double-fire when
  // browser extensions or IME compositors replay keydown events.
  addKeyboardShortcuts() {
    return { "Mod-Enter": () => this.editor.commands.setHardBreak() }
  },

  addProseMirrorPlugins() {
    const editor = this.editor
    return [
      new Plugin({
        key: new PluginKey("hardBreakShiftEnter"),
        props: {
          // `handleKeyDown` runs BEFORE ProseMirror's own keymap plugins,
          // so returning `true` here stops the event from reaching any
          // other handler - no double-fire is possible.
          handleKeyDown(_view, event) {
            if (event.key === "Enter" && event.shiftKey && !event.ctrlKey && !event.metaKey && !event.altKey) {
              event.preventDefault()
              const now = Date.now()
              const diff = now - lastShiftEnterTime

              if (diff < 250) {
                return true // swallow duplicate event completely
              }
              lastShiftEnterTime = now

              editor.commands.setHardBreak()
              return true
            }
            return false
          },
        },
      }),
    ]
  },

  addStorage() {
    return {
      markdown: {
        serialize(state: MarkdownState, node: MarksBearing, parent: ParentNode, index: number) {
          const prev = index > 0 ? parent.child(index - 1) : null

          if (hasCodeFence(node) || (prev && hasCodeFence(prev))) {
            state.write("\n")
            return
          }

          for (let i = index + 1; i < parent.childCount; i++) {
            if (parent.child(i).type !== node.type) {
              state.write("\\\n")
              return
            }
          }
        },
        parse: {
          // handled by markdown-it
        },
      },
    }
  },
})
