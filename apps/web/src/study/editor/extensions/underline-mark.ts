import { Mark } from '@tiptap/core'
import { createLiveMarkdownRule } from './markdown-live-input-rule'
import { createLiveMarkdownParseHook } from './markdown-live-parse'
import { toggleLiveMarkdownMark } from './markdown-live-toggle'

const DELIMITER = '__'
// CommonMark has no underline concept, and `__text__` is canonically Bold's
// own alternate syntax in every standard markdown parser (including
// markdown-it, which renderer/markdown-instance.ts and tiptap-markdown's
// content-loading both go through)-so this only stays unambiguous within
// the live composer, where BoldMark's own input regex (bold-mark.ts) only
// ever matches `**`, never `__`. Loading previously-sent markdown back in
// (editing a sent message, copy/paste round-trips) will have `__text__`
// parsed as bold, not underline, since that parse goes through markdown-it
// itself rather than this mark's own input rule. If that turns out to
// matter in practice, the fix belongs in the renderer/markdown-it config,
// not here.
const underlineInputRegex = /(?:^|\s)(__(?!\s+__)((?:[^_]+))__(?!\s+__))$/

/**
 * See bold-mark.ts for the full explanation-same pattern, `__` instead of
 * `**`, `<u>` instead of `<strong>`. `inclusive: false` too, same reason.
 */
export const UnderlineMark = Mark.create({
  name: 'underline',
  inclusive: false,

  parseHTML() {
    return [{ tag: 'u' }]
  },

  renderHTML({ HTMLAttributes }) {
    return ['u', HTMLAttributes, 0]
  },

  addStorage() {
    return {
      markdown: {
        serialize: { open: '', close: '', escape: false, mixable: true, expelEnclosingWhitespace: true },
        parse: { updateDOM: createLiveMarkdownParseHook('u', DELIMITER) },
      },
    }
  },

  addInputRules() {
    return [
      createLiveMarkdownRule(
        underlineInputRegex,
        this.type,
        this.editor.schema.marks.markdownDelimiter,
        DELIMITER.length,
      ),
    ]
  },

  addCommands() {
    return {
      setUnderline:
        () =>
        ({ commands }: { commands: { setMark: (name: string) => boolean } }) =>
          commands.setMark(this.name),
      unsetUnderline:
        () =>
        ({ commands }: { commands: { unsetMark: (name: string) => boolean } }) =>
          commands.unsetMark(this.name),
      toggleUnderline: () => toggleLiveMarkdownMark(this.type, this.editor.schema.marks.markdownDelimiter, DELIMITER),
    }
  },

  addKeyboardShortcuts() {
    return {
      'Mod-u': () => this.editor.commands.toggleUnderline(),
      'Mod-U': () => this.editor.commands.toggleUnderline(),
    }
  },
})

declare module '@tiptap/core' {
  interface Commands<ReturnType> {
    underline: { setUnderline: () => ReturnType; toggleUnderline: () => ReturnType; unsetUnderline: () => ReturnType }
  }
}
