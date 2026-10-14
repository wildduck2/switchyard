import { expect, it } from "bun:test"

import { nodeOfTerm, termId } from "../protocol"

it("maps terms to nodes", () => {
  expect(termId(2)).toBe("node2")
  expect(nodeOfTerm("node3")).toBe(3)
  for (const bad of ["node0", "node10", "node", "x1", "node1 "]) expect(nodeOfTerm(bad)).toBeNull()
})

it("has one terminal on a node, its user's, and none for root, who is sudo away in it", () => {
  for (const bad of ["node2-root", "node2-admin", "node2-user"]) expect(nodeOfTerm(bad)).toBeNull()
})

it("has no terminal but the nodes'", () => {
  for (const t of ["editor", "node0", "node10", "Node1"]) expect(nodeOfTerm(t)).toBeNull()
})
