import { expect, it } from "bun:test"

import { EDITOR_TERM, nodeOfTerm, termId } from "../protocol"

it("maps terms to nodes", () => {
  expect(termId(2)).toBe("node2")
  expect(nodeOfTerm("node3")).toBe(3)
  for (const bad of ["node0", "node10", "node", "x1", "node1 "]) expect(nodeOfTerm(bad)).toBeNull()
})

it("runs the editor on node 1", () => {
  expect(EDITOR_TERM).toBe("editor")
  expect(nodeOfTerm(EDITOR_TERM)).toBe(1)
  for (const bad of ["editor ", "Editor", "editor1"]) expect(nodeOfTerm(bad)).toBeNull()
})
