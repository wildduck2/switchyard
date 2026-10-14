import { describe, expect, it } from "bun:test"
import type { Root } from "mdast"

import { remarkModuleLinks } from "../module-links"

const links = { course: "docker", modules: ["zero", "config", "images"] }
const run = (tree: Root) => {
  remarkModuleLinks(links)()(tree)
  return tree
}

describe("remarkModuleLinks", () => {
  it("links each Module N in text to that module", () => {
    const tree = run({ type: "root", children: [{ type: "paragraph", children: [{ type: "text", value: "Module 1 and Module 3 (Module 9)." }] }] })
    expect(tree.children[0]).toEqual({
      type: "paragraph",
      children: [
        { type: "link", url: "#/learn/docker/zero", children: [{ type: "text", value: "Module 1" }] },
        { type: "text", value: " and " },
        { type: "link", url: "#/learn/docker/images", children: [{ type: "text", value: "Module 3" }] },
        { type: "text", value: " (Module 9)." },
      ],
    })
  })

  it("leaves headings, code and existing links alone", () => {
    const tree: Root = {
      type: "root",
      children: [
        { type: "heading", depth: 2, children: [{ type: "text", value: "Module 1" }] },
        {
          type: "paragraph",
          children: [
            { type: "inlineCode", value: "Module 1" },
            { type: "link", url: "x", children: [{ type: "text", value: "Module 2" }] },
          ],
        },
      ],
    }
    const before = structuredClone(tree)
    expect(run(tree)).toEqual(before)
  })
})
