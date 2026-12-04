import { Mark, mergeAttributes } from '@tiptap/core'

/**
 * The composer's ` ```lang ... ``` ` fence, built the same way as
 * bold-mark.ts/spoiler-mark.ts etc: the backtick characters are real,
 * individually-backspacable text living in the document, muted via the
 * shared `markdownDelimiter` mark stacked on just the two three-backtick
 * runs (see markdown-delimiter-mark.ts). The language identifier right
 * after the opening fence (`ts` in "```ts") is deliberately left *out* of
 * that delimiter range-it still carries `codeFence` (so it gets the
 * mark's own mono/sizing treatment via slate-leaf-decorations.ts's
 * `CONTENT_CLASS`), just not `markdownDelimiter`, so it renders as plain,
 * unmuted text instead of dimmed like the backticks around it.
 *
 * No `addInputRules`, unlike every other live-markdown mark here: this
 * construct spans multiple lines (opening fence, one or more
 * `hardBreak`-separated content lines, closing fence)-`InputRule` only
 * ever matches text in the current textblock up to the cursor, so it
 * structurally can't recognize a pattern that closes several hard breaks
 * later. `CodeFenceIntegrity` (code-fence-integrity.ts) is the only path
 * in, adapted from what used to be a Node-based conversion (before code
 * fences became a mark like every other formatting construct here): same
 * line-scanning, but applying this mark over the existing text/hardBreak
 * range instead of replacing it with a dedicated `codeBlock` node.
 */
export const CodeFenceMark = Mark.create({
  name: 'codeFence',
  excludes: 'bold italic underline strike spoiler code codeFence',
  inclusive: false,

  parseHTML() {
    return [{ tag: 'span[data-code-fence]' }]
  },

  renderHTML({ HTMLAttributes }) {
    return ['span', mergeAttributes(HTMLAttributes, { 'data-code-fence': '', 'data-slot': 'code-fence' }), 0]
  },

  addStorage() {
    return {
      markdown: {
        serialize: { open: '', close: '', escape: false, mixable: true, expelEnclosingWhitespace: true },
        parse: { updateDOM: parseCodeFenceHTML },
      },
    }
  },
})

/**
 * Counterpart to `createLiveMarkdownParseHook` (markdown-live-parse.ts) for
 * this mark specifically-not built on that generic helper, since a fence
 * isn't a single-tag inline wrap: it needs a language pulled out of the
 * code element's `language-*` class, real `<br>` elements between lines (so
 * they parse into real `hardBreak` nodes, not text containing literal `\n`,
 * which this schema's text nodes are never expected to carry), and the
 * delimiter spans placed around only the backticks, not the language text.
 *
 * `markdown-it`'s own fence renderer (patched by tiptap-markdown to trim
 * exactly one trailing newline off the whole rendered chunk, see
 * `MarkdownParser.withPatchedRenderer`) still leaves one trailing `\n`
 * *inside* the `<code>` element itself, right before `</code>`-same
 * reason `renderer/plugins/code-block.tsx` strips it before rendering.
 */
function parseCodeFenceHTML(element: HTMLElement): void {
  const doc = element.ownerDocument

  for (const codeEl of Array.from(element.querySelectorAll('pre > code'))) {
    const pre = codeEl.parentElement
    if (!pre) continue

    const lang = /(?:^|\s)language-(\S+)/.exec(codeEl.className)?.[1] ?? ''
    const text = (codeEl.textContent ?? '').replace(/\n$/, '')

    const wrapper = doc.createElement('span')
    wrapper.setAttribute('data-code-fence', '')

    const openDelimiter = doc.createElement('span')
    openDelimiter.setAttribute('data-markdown-delimiter', '')
    openDelimiter.textContent = '```'
    wrapper.append(openDelimiter)
    if (lang) wrapper.append(doc.createTextNode(lang))
    wrapper.append(doc.createElement('br'))

    for (const line of text.split('\n')) {
      wrapper.append(doc.createTextNode(line))
      wrapper.append(doc.createElement('br'))
    }

    const closeDelimiter = doc.createElement('span')
    closeDelimiter.setAttribute('data-markdown-delimiter', '')
    closeDelimiter.textContent = '```'
    wrapper.append(closeDelimiter)

    const paragraph = doc.createElement('p')
    paragraph.append(wrapper)
    pre.replaceWith(paragraph)
  }
}
