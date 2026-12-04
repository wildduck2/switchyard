import { Mark } from '@tiptap/core'
import { createLiveMarkdownRule } from './markdown-live-input-rule'
import { createLiveMarkdownParseHook } from './markdown-live-parse'
import { toggleLiveMarkdownMark } from './markdown-live-toggle'

const DELIMITER = '**'
const boldInputRegex = /(?:^|\s)(\*\*(?!\s+\*\*)((?:[^*]+))\*\*(?!\s+\*\*))$/

/**
 * Built from scratch (no `@tiptap/extension-bold` dependency)-same schema
 * name ("bold") and semantic `<strong>` tag as the stock extension, but:
 * - `renderHTML` is the plain default (`['strong', attrs, 0]`)-there's no
 *   wrapper needed since the `**` delimiters are now real text inside the
 *   mark's own range, muted via the separate `markdownDelimiter` mark
 *   stacked on just those characters (see markdown-delimiter-mark.ts).
 * - `addStorage`: `open`/`close` are empty and `escape: false`-the `**`
 *   are already present verbatim in the text, so serialization must neither
 *   add its own wrapper (that would double them up: "****text****") nor
 *   backslash-escape the asterisks (prosemirror-markdown escapes stray `*`
 *   in plain text by default).
 * - `addInputRules`/`addCommands`: typing `**text**`-or toggling a plain
 *   selection from the toolbar-keeps the delimiters as real,
 *   individually-backspacable text instead of consuming them into an
 *   invisible mark.
 * - `inclusive: false`-ProseMirror's default (`true`) would make typing
 *   immediately after the closing `**` inherit the mark, extending it onto
 *   the new character. That's wrong on its own (finishing bold and
 *   continuing to type shouldn't still be bold), and it actively corrupts
 *   things here specifically: the extended range's last two characters
 *   would no longer read as the literal `**`, and
 *   markdown-delimiter-integrity.ts's self-healing check-which exists to
 *   strip a mark the moment its delimiters break-would (correctly, given
 *   what it sees) strip the mark from the *entire* original range, not just
 *   fail to extend it onto the new character.
 */
export const BoldMark = Mark.create({
  name: 'bold',
  inclusive: false,

  parseHTML() {
    return [{ tag: 'strong' }, { tag: 'b' }]
  },

  renderHTML({ HTMLAttributes }) {
    return ['strong', HTMLAttributes, 0]
  },

  addStorage() {
    return {
      markdown: {
        serialize: { open: '', close: '', escape: false, mixable: true, expelEnclosingWhitespace: true },
        parse: { updateDOM: createLiveMarkdownParseHook('strong', DELIMITER) },
      },
    }
  },

  addInputRules() {
    return [
      createLiveMarkdownRule(boldInputRegex, this.type, this.editor.schema.marks.markdownDelimiter, DELIMITER.length),
    ]
  },

  addCommands() {
    return {
      setBold:
        () =>
        ({ commands }: { commands: { setMark: (name: string) => boolean } }) =>
          commands.setMark(this.name),
      unsetBold:
        () =>
        ({ commands }: { commands: { unsetMark: (name: string) => boolean } }) =>
          commands.unsetMark(this.name),
      toggleBold: () => toggleLiveMarkdownMark(this.type, this.editor.schema.marks.markdownDelimiter, DELIMITER),
    }
  },

  addKeyboardShortcuts() {
    return { 'Mod-b': () => this.editor.commands.toggleBold(), 'Mod-B': () => this.editor.commands.toggleBold() }
  },
})

declare module '@tiptap/core' {
  interface Commands<ReturnType> {
    bold: { setBold: () => ReturnType; toggleBold: () => ReturnType; unsetBold: () => ReturnType }
  }
}
