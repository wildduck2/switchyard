import { Mark } from '@tiptap/core'
import { createLiveMarkdownRule } from './markdown-live-input-rule'
import { createLiveMarkdownParseHook } from './markdown-live-parse'
import { toggleLiveMarkdownMark } from './markdown-live-toggle'

const DELIMITER = '~~'
const strikeInputRegex = /(?:^|\s)(~~(?!\s+~~)((?:[^~]+))~~(?!\s+~~))$/

/**
 * See bold-mark.ts for the full explanation-same pattern, `~~` instead of
 * `**`, `<s>` instead of `<strong>`. `inclusive: false` too, same reason.
 */
export const StrikeMark = Mark.create({
  name: 'strike',
  inclusive: false,

  parseHTML() {
    return [{ tag: 's' }, { tag: 'del' }, { tag: 'strike' }]
  },

  renderHTML({ HTMLAttributes }) {
    return ['s', HTMLAttributes, 0]
  },

  addStorage() {
    return {
      markdown: {
        serialize: { open: '', close: '', escape: false, mixable: true, expelEnclosingWhitespace: true },
        parse: { updateDOM: createLiveMarkdownParseHook('s', DELIMITER) },
      },
    }
  },

  addInputRules() {
    return [
      createLiveMarkdownRule(strikeInputRegex, this.type, this.editor.schema.marks.markdownDelimiter, DELIMITER.length),
    ]
  },

  addCommands() {
    return {
      setStrike:
        () =>
        ({ commands }: { commands: { setMark: (name: string) => boolean } }) =>
          commands.setMark(this.name),
      unsetStrike:
        () =>
        ({ commands }: { commands: { unsetMark: (name: string) => boolean } }) =>
          commands.unsetMark(this.name),
      toggleStrike: () => toggleLiveMarkdownMark(this.type, this.editor.schema.marks.markdownDelimiter, DELIMITER),
    }
  },

  addKeyboardShortcuts() {
    return { 'Mod-Shift-s': () => this.editor.commands.toggleStrike() }
  },
})

declare module '@tiptap/core' {
  interface Commands<ReturnType> {
    strike: { setStrike: () => ReturnType; toggleStrike: () => ReturnType; unsetStrike: () => ReturnType }
  }
}
