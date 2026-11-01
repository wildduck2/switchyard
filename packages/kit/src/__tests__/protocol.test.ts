import { expect, it } from "bun:test"

import { nodeOfTerm, PROTOCOL, shellOfTerm, termId } from "../protocol"

it("maps terms to nodes", () => {
  expect(termId(2)).toBe("node2")
  expect(nodeOfTerm("node3")).toBe(3)
  for (const bad of ["node0", "node10", "node", "x1", "node1 "]) expect(nodeOfTerm(bad)).toBeNull()
})

it("has one terminal on a node, its user's, and none for root, who is sudo away in it", () => {
  for (const bad of ["node2-root", "node2-admin", "node2-user"]) expect(nodeOfTerm(bad)).toBeNull()
})

it("has a terminal per shell on a node, all of them its user's", () => {
  expect(termId(1)).toBe("node1")
  expect(termId(2, "bash")).toBe("node2-bash")
  expect(nodeOfTerm("node2-bash")).toBe(2)
  expect(shellOfTerm("node2-bash")).toBe("bash")
  expect(shellOfTerm("node1")).toBeNull()
  for (const bad of ["node1-", "node1-Bash", "node0-bash", "node1-/bin/sh", "node1-bash-x"]) {
    expect(nodeOfTerm(bad)).toBeNull()
    expect(shellOfTerm(bad)).toBeNull()
  }
})

it("speaks protocol 7 or later, as a protocol 6 runner drops a shell's terminal without a word", () => {
  // runner 0.3.0's parser takes node<n> alone: an app on its protocol would ask it for node1-bash,
  // pass the hello, and wait for ever on a terminal that never opens
  expect(PROTOCOL).toBeGreaterThanOrEqual(7)
})

it("has no terminal but the nodes'", () => {
  for (const t of ["editor", "node0", "node10", "Node1"]) expect(nodeOfTerm(t)).toBeNull()
})
