/** the text of a Markdown syntax node and everything under it: what the reader sees, without the markup */
function textOf(node: unknown): string {
  if (!node || typeof node !== "object") return ""
  const n = node as { type?: string; value?: unknown; children?: unknown[] }
  if (n.type === "text" && typeof n.value === "string") return n.value
  return (n.children ?? []).map(textOf).join("")
}

/**
 * The id a lesson heading carries: its words, lowercased and joined by dashes.
 *
 * Read from the heading's syntax node rather than from its rendered children, which hold
 * elements wherever the heading has code, a link or emphasis in it.
 */
export function headingId(node: unknown): string {
  return textOf(node)
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-|-$/g, "")
}
