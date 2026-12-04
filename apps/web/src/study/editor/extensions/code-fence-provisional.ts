import { Extension } from "@tiptap/core"
import type { Node as ProseMirrorNode } from "@tiptap/pm/model"
import { Plugin, PluginKey } from "@tiptap/pm/state"
import { Decoration, DecorationSet } from "@tiptap/pm/view"
import { highlightContentDecorations } from "./code-fence-highlight"
import { findProvisional } from "./code-fence-integrity"

// Same classes a real, completed fence's own delimiter/content leaves get
// from `slate-leaf-decorations.ts`-this is a preview of exactly what
// they'll look like once `CodeFenceIntegrity` actually applies the real
// mark, not a distinct style of its own.
const DELIMITER_CLASS = "text-muted font-mono text-[13.6px]!"
const CONTENT_CLASS = "font-mono text-[13.6px]!"

/**
 * Treats the still-open fence at the end of a paragraph (if any --
 * `findProvisional`, see code-fence-integrity.ts's `scanFences`) as though
 * it were already complete: opening backticks muted, language plain,
 * everything after it monospaced and syntax-highlighted. Recomputed on
 * every doc-changing transaction, same as the highlighting it borrows from
 * `code-fence-highlight.ts`, so it tracks whatever's been typed so far live.
 *
 * `findProvisional` already accounts for any *complete* fences earlier in
 * the same paragraph (text before, between, or after them is left alone by
 * definition-it isn't part of the still-open fence at the end), so this
 * plugin never needs to check for or skip around `CodeFenceIntegrity`'s own
 * marks itself.
 *
 * Nothing here is a mark-purely decoration, exactly like
 * `CodeFenceLivePreview`'s per-backtick muting. `getMarkdown()` is
 * unaffected either way; the boundary only becomes real (and permanent, and
 * self-healing) once `CodeFenceIntegrity` actually applies `codeFence`.
 */
function buildProvisionalDecorations(doc: ProseMirrorNode): DecorationSet {
  const decorations: Decoration[] = []

  doc.forEach((node, pos) => {
    if (node.type.name !== "paragraph") return

    const provisional = findProvisional(node, pos)
    if (!provisional) return

    decorations.push(Decoration.inline(provisional.openFrom, provisional.openTo, { class: DELIMITER_CLASS }))
    if (provisional.openLineTo > provisional.openTo) {
      decorations.push(Decoration.inline(provisional.openTo, provisional.openLineTo, { class: CONTENT_CLASS }))
    }

    const lastContentLine = provisional.contentLines[provisional.contentLines.length - 1]
    if (lastContentLine) {
      decorations.push(Decoration.inline(provisional.openLineTo, lastContentLine.to, { class: CONTENT_CLASS }))
    }

    decorations.push(...highlightContentDecorations(provisional.lang, provisional.contentLines))
  })

  return DecorationSet.create(doc, decorations)
}

export const codeFenceProvisionalKey = new PluginKey<DecorationSet>("codeFenceProvisional")

export const CodeFenceProvisional = Extension.create({
  name: "codeFenceProvisional",

  addProseMirrorPlugins() {
    const key = codeFenceProvisionalKey
    return [
      new Plugin({
        key,
        state: {
          init: (_, { doc }) => buildProvisionalDecorations(doc),
          apply: (tr, decorations) => (tr.docChanged ? buildProvisionalDecorations(tr.doc) : decorations),
        },
        props: { decorations: (state) => key.getState(state) },
      }),
    ]
  },
})
