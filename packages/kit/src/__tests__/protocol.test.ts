import { expect, it } from "bun:test"

import { asOfTerm, nodeOfTerm, termId } from "../protocol"

it("maps terms to nodes", () => {
  expect(termId(2)).toBe("node2")
  expect(nodeOfTerm("node3")).toBe(3)
  for (const bad of ["node0", "node10", "node", "x1", "node1 "]) expect(nodeOfTerm(bad)).toBeNull()
})

it("gives root's terminal on a node an id of its own", () => {
  expect(termId(2)).toBe("node2")
  expect(termId(2, "user")).toBe("node2")
  expect(termId(2, "root")).toBe("node2-root")
  expect(nodeOfTerm("node2-root")).toBe(2)
  expect(asOfTerm("node2-root")).toBe("root")
  expect(asOfTerm("node2")).toBe("user")
  for (const bad of ["node2-admin", "node2-root ", "node-root", "node0-root", "node2-rootx"]) expect(nodeOfTerm(bad)).toBeNull()
})

it("has no terminal but the nodes'", () => {
  for (const t of ["editor", "node0", "node10", "Node1"]) expect(nodeOfTerm(t)).toBeNull()
})
