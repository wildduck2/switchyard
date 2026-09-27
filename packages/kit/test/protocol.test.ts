import { expect, it } from "bun:test"

import { nodeOfTerm, termId } from "../src/protocol"

it("maps terms to nodes", () => {
  expect(termId(2)).toBe("node2")
  expect(nodeOfTerm("node3")).toBe(3)
  for (const bad of ["node0", "node10", "node", "x1", "node1 "]) expect(nodeOfTerm(bad)).toBeNull()
})
