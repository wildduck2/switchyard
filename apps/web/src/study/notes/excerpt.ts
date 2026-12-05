/**
 * Plain-text views of a TipTap JSON note, for list previews and for deciding a note is empty.
 * Inline nodes concatenate; blocks are joined with a space; whitespace is collapsed.
 */
type DocNode = { type?: string; text?: string; content?: DocNode[] }

function inlineText(node: DocNode): string {
  if (typeof node.text === "string") return node.text
  if (node.type === "hardBreak") return " "
  if (Array.isArray(node.content)) return node.content.map(inlineText).join("")
  return ""
}

function plainText(doc: unknown): string {
  if (!doc || typeof doc !== "object") return ""
  const content = (doc as DocNode).content
  if (!Array.isArray(content)) return ""
  return content.map(inlineText).join(" ").replace(/\s+/g, " ").trim()
}

/** a one-line preview of the note, at most `max` characters, with an ellipsis when cut */
export function excerptFromDoc(doc: unknown, max = 160): string {
  const text = plainText(doc)
  if (text.length <= max) return text
  return `${text.slice(0, max).trimEnd()}…`
}

/** true when the note has no visible text: an empty editor saves no note */
export function isEmptyDoc(doc: unknown): boolean {
  return plainText(doc) === ""
}
