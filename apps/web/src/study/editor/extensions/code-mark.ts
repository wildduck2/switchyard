import { Mark } from '@tiptap/core'
import { createLiveMarkdownRule } from './markdown-live-input-rule'
import { createLiveMarkdownParseHook } from './markdown-live-parse'
import { toggleLiveMarkdownMark } from './markdown-live-toggle'

const DELIMITER = '`'
// Same whitespace-boundary shape as bold/italic/strike, rather than stock
// Code's own mid-word-friendly matcher-consistency with the other three
// live-markdown marks matters more here than backtick's usual permissiveness.
const codeInputRegex = /(?:^|\s)(`(?!\s+`)((?:[^`]+))`(?!\s+`))$/

/**
 * See bold-mark.ts for the full explanation-same pattern, `` ` `` instead
 * of `**`, `<code>` instead of `<strong>`. Also keeps the three schema-level
 * properties the stock `@tiptap/extension-code` sets that aren't about
 * markdown at all: `code: true` (schema-visible flag other extensions can
 * check via `mark.type.spec.code`), and `exitable: true` (arrow keys can
 * leave the mark at its boundary instead of getting stuck). `inclusive:
 * false` on top of those-see bold-mark.ts for why.
 *
 * `excludes` is NOT the stock extension's `'_'` (ProseMirror's "excludes
 * literally every other mark" wildcard)-deliberately naming the other
 * formatting marks instead of using the wildcard. `'_'` also excludes
 * `markdownDelimiter`, and `Mark.addToSet` checks exclusion in *both*
 * directions (a mark already in the set can veto a new one, not just the
 * reverse)-so with the wildcard, `tr.addMark(..., markdownDelimiterType)`
 * on a code span's own backtick characters silently no-ops after `code`
 * itself has already been applied, leaving the backticks as the *only*
 * plain-text run with no node-boundary from the content beside them.
 * `MarkdownDelimiterIntegrity`'s node-boundary check (see
 * markdown-delimiter-integrity.ts) depends on exactly that boundary to
 * treat a delimiter as intact-without it, every code mark read as
 * "broken" the instant it was applied and got stripped immediately,
 * regardless of how it was added (toolbar toggle, input rule, or typing).
 */
export const CodeMark = Mark.create({
  name: 'code',
  excludes: 'bold italic underline strike spoiler code',
  code: true,
  exitable: true,
  inclusive: false,

  parseHTML() {
    return [{ tag: 'code' }]
  },

  renderHTML({ HTMLAttributes }) {
    return ['code', HTMLAttributes, 0]
  },

  addStorage() {
    return {
      markdown: {
        serialize: { open: '', close: '', escape: false, mixable: true, expelEnclosingWhitespace: true },
        // `code:not(pre > code)`, not bare `code`: `parse.updateDOM` hooks
        // across every registered extension all run over the *same* shared
        // element (see `MarkdownParser.parse`), and a fenced code block's
        // `<pre><code>`-rendered by markdown-it's own fence rule, still
        // present at this point, before code-fence-mark.ts's own
        // `parseCodeFenceHTML` hook replaces it-is a `<code>` element
        // too. Without this exclusion, inline code's hook would prepend/
        // append its own literal backtick delimiter spans *inside* the
        // fence's `<code>`, and `parseCodeFenceHTML`-reading that
        // element's `textContent` to reconstruct the fence's literal source
        //-would pick up those extra backticks as if they'd been part of
        // the code all along, corrupting a pasted or `content`-prop-loaded
        // fence regardless of which extension's hook happens to run first.
        parse: { updateDOM: createLiveMarkdownParseHook('code:not(pre > code)', DELIMITER) },
      },
    }
  },

  addInputRules() {
    return [
      createLiveMarkdownRule(codeInputRegex, this.type, this.editor.schema.marks.markdownDelimiter, DELIMITER.length),
    ]
  },

  addCommands() {
    return {
      setCode:
        () =>
        ({ commands }: { commands: { setMark: (name: string) => boolean } }) =>
          commands.setMark(this.name),
      unsetCode:
        () =>
        ({ commands }: { commands: { unsetMark: (name: string) => boolean } }) =>
          commands.unsetMark(this.name),
      toggleCode: () => toggleLiveMarkdownMark(this.type, this.editor.schema.marks.markdownDelimiter, DELIMITER),
    }
  },

  addKeyboardShortcuts() {
    return { 'Mod-e': () => this.editor.commands.toggleCode() }
  },
})

declare module '@tiptap/core' {
  interface Commands<ReturnType> {
    code: { setCode: () => ReturnType; toggleCode: () => ReturnType; unsetCode: () => ReturnType }
  }
}
