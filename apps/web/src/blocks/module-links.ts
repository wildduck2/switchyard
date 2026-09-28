import type { Nodes, PhrasingContent, Root } from "mdast"
import { createContext } from "react"

/** the course whose "Module N" mentions become links; pages a learner should not leave by accident, like exams, set none */
export interface ModuleLinks {
  course: string
  /** module ids in outline order */
  modules: readonly string[]
}

export const ModuleLinksContext = createContext<ModuleLinks | null>(null)

const MENTION = /\bModule (\d+)\b/g
// text in these stays as it is: it is already a link, a heading, or code
const SKIP = new Set(["link", "linkReference", "heading", "inlineCode", "code"])

function split(value: string, links: ModuleLinks): PhrasingContent[] {
  const out: PhrasingContent[] = []
  let last = 0
  for (const m of value.matchAll(MENTION)) {
    const id = links.modules[Number(m[1]) - 1]
    if (!id) continue
    if (m.index > last) out.push({ type: "text", value: value.slice(last, m.index) })
    out.push({ type: "link", url: `#/learn/${links.course}/${id}`, children: [{ type: "text", value: m[0] }] })
    last = m.index + m[0].length
  }
  if (last === 0) return [{ type: "text", value }]
  if (last < value.length) out.push({ type: "text", value: value.slice(last) })
  return out
}

function walk(node: Nodes, links: ModuleLinks) {
  if (!("children" in node) || SKIP.has(node.type)) return
  node.children = (node.children as Nodes[]).flatMap((child): Nodes[] => {
    if (child.type === "text") return split(child.value, links)
    walk(child, links)
    return [child]
  }) as typeof node.children
}

/** remark plugin: "Module 7" links to the course's seventh module */
export const remarkModuleLinks = (links: ModuleLinks) => () => (tree: Root) => walk(tree, links)
