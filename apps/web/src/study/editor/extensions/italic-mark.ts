import { Mark } from '@tiptap/core'
import { createLiveMarkdownRule } from './markdown-live-input-rule'
import { createLiveMarkdownParseHook } from './markdown-live-parse'
import { toggleLiveMarkdownMark } from './markdown-live-toggle'

const DELIMITER = '*'
const italicInputRegex = /(?:^|\s)(\*(?!\s+\*)((?:[^*]+))\*(?!\s+\*))$/

/**
 * See bold-mark.ts for the full explanation-same pattern, `*` instead of
 * `**`, `<em>` instead of `<strong>`. `inclusive: false` too, same reason.
 */
export const ItalicMark = Mark.create({
  name: 'italic',
  inclusive: false,

  parseHTML() {
    return [{ tag: 'em' }, { tag: 'i' }]
  },

  renderHTML({ HTMLAttributes }) {
    return ['em', HTMLAttributes, 0]
  },

  addStorage() {
    return {
      markdown: {
        serialize: { open: '', close: '', escape: false, mixable: true, expelEnclosingWhitespace: true },
        parse: { updateDOM: createLiveMarkdownParseHook('em', DELIMITER) },
      },
    }
  },

  addInputRules() {
    return [
      createLiveMarkdownRule(italicInputRegex, this.type, this.editor.schema.marks.markdownDelimiter, DELIMITER.length),
    ]
  },

  addCommands() {
    return {
      setItalic:
        () =>
        ({ commands }: { commands: { setMark: (name: string) => boolean } }) =>
          commands.setMark(this.name),
      unsetItalic:
        () =>
        ({ commands }: { commands: { unsetMark: (name: string) => boolean } }) =>
          commands.unsetMark(this.name),
      toggleItalic: () => toggleLiveMarkdownMark(this.type, this.editor.schema.marks.markdownDelimiter, DELIMITER),
    }
  },

  addKeyboardShortcuts() {
    return { 'Mod-i': () => this.editor.commands.toggleItalic(), 'Mod-I': () => this.editor.commands.toggleItalic() }
  },
})

declare module '@tiptap/core' {
  interface Commands<ReturnType> {
    italic: { setItalic: () => ReturnType; toggleItalic: () => ReturnType; unsetItalic: () => ReturnType }
  }
}
