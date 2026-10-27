import { describe, expect, it } from "bun:test"

import { type ClientMsg, type SandboxInfo, STOPPED } from "@switchyard/kit/protocol"

import { Terms } from "../terms"

const sandbox = (nodes: number[]): SandboxInfo => ({
  ...STOPPED,
  phase: "ready",
  profile: "rust",
  nodes: nodes.map((n) => ({ n, container: `c${n}`, phase: "ready" })),
})

function setup(ready = true) {
  const sent: ClientMsg[] = []
  const state = { ready }
  const terms = new Terms(
    (m) => sent.push(m),
    () => state.ready,
  )
  const seen: string[] = []
  terms.onData("node1", (d) => seen.push(d))
  return { terms, sent, state, seen }
}

describe("Terms", () => {
  it("starts a node's shell once its node is ready, at the size its view asked for", () => {
    const { terms, sent, state } = setup(false)
    terms.start("node2", 90, 20)
    expect(sent).toEqual([])
    state.ready = true
    terms.sandbox(sandbox([1, 2]))
    expect(sent).toEqual([{ t: "term.start", term: "node2", node: 2, cols: 90, rows: 20 }])
  })

  it("starts a session when its first view is made", () => {
    const { terms, sent } = setup()
    terms.attach("node1", 90, 20)
    expect(sent).toEqual([{ t: "term.start", term: "node1", node: 1, cols: 90, rows: 20 }])
  })

  it("starts a shell's terminal with that shell, beside the node's own", () => {
    const { terms, sent } = setup()
    terms.start("node1-bash", 80, 24)
    terms.start("node1", 80, 24)
    expect(sent).toEqual([
      { t: "term.start", term: "node1-bash", node: 1, cols: 80, rows: 24, shell: "bash" },
      { t: "term.start", term: "node1", node: 1, cols: 80, rows: 24 },
    ])
  })

  it("starts no terminal for root: a node has one, its user's, with root sudo away in it", () => {
    const { terms, sent } = setup()
    terms.attach("node1-root", 90, 20)
    expect(sent).toEqual([])
  })

  it("leaves a shell that exited closed through the sandbox's updates and new views until Enter", () => {
    const { terms, sent, seen } = setup()
    terms.attach("node1", 80, 24)
    // the shell exits, the sandbox says it is ready again, and the dock makes its views again
    terms.exit("node1")
    terms.sandbox(sandbox([1]))
    terms.attach("node1", 80, 24)
    expect(sent).toHaveLength(1)
    expect(seen.at(-1)).toContain("shell exited, press Enter for a new one")
    terms.input("node1", "x")
    expect(sent).toHaveLength(1)
    terms.input("node1", "\r")
    expect(sent.at(-1)).toEqual({ t: "term.start", term: "node1", node: 1, cols: 80, rows: 24 })
  })
  it("says so when a node's shell exits, and leaves it closed through the sandbox's updates", () => {
    const { terms, sent } = setup()
    const seen: string[] = []
    terms.onData("node1", (d) => seen.push(d))
    terms.start("node1", 80, 24)
    terms.exit("node1")
    terms.sandbox(sandbox([1]))
    expect(sent).toHaveLength(1)
    expect(seen.at(-1)).toContain("shell exited, press Enter for a new one")
  })

  it("ends a session whose node is gone", () => {
    const { terms } = setup()
    const seen: string[] = []
    terms.onData("node2", (d) => seen.push(d))
    terms.start("node2", 80, 24)
    terms.sandbox(sandbox([1]))
    expect(seen.at(-1)).toContain("node 2 was removed")
  })

  it("forgets the output and blanks the views on clear", () => {
    const { terms, seen } = setup()
    terms.start("node1", 80, 24)
    terms.data("node1", "text")
    terms.clear("node1")
    expect(terms.buffer("node1")).toBe("")
    expect(seen.at(-1)).toBe("\x1b[H\x1b[2J\x1b[3J")
  })
})
