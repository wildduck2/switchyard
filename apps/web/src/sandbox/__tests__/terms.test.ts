import { describe, expect, it } from "bun:test"

import { type ClientMsg, EDITOR_TERM, type SandboxInfo, STOPPED } from "@switchyard/kit/protocol"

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
  terms.onData(EDITOR_TERM, (d) => seen.push(d))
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

  it("starts the editor on node 1, in the folder it was given", () => {
    const { terms, sent } = setup()
    terms.editorFolder("/root/lab/minigrep")
    expect(sent).toEqual([])
    terms.start(EDITOR_TERM, 80, 24)
    expect(sent).toEqual([{ t: "term.start", term: EDITOR_TERM, node: 1, cols: 80, rows: 24, folder: "/root/lab/minigrep" }])
  })

  it("restarts the editor on another folder once the old session has exited", () => {
    const { terms, sent, seen } = setup()
    terms.start(EDITOR_TERM, 80, 24)
    terms.data(EDITOR_TERM, "old screen")
    terms.editorFolder("/root/lab/b")
    expect(sent.at(-1)).toEqual({ t: "term.close", term: EDITOR_TERM })
    // what the old session says while it closes is not shown
    terms.data(EDITOR_TERM, "old goodbye")
    expect(seen).toEqual(["old screen"])
    terms.exit(EDITOR_TERM)
    expect(sent.at(-1)).toEqual({ t: "term.start", term: EDITOR_TERM, node: 1, cols: 80, rows: 24, folder: "/root/lab/b" })
    expect(seen.at(-1)).toBe("\x1bc")
    expect(terms.buffer(EDITOR_TERM)).toBe("\x1bc")
  })

  it("keeps the editor running when the folder is the same", () => {
    const { terms, sent } = setup()
    terms.editorFolder("/root/lab/a")
    terms.start(EDITOR_TERM, 80, 24)
    terms.editorFolder("/root/lab/a")
    expect(sent.map((m) => m.t)).toEqual(["term.start"])
  })

  it("says so when the editor closes, and opens it again on Enter", () => {
    const { terms, sent, seen } = setup()
    terms.start(EDITOR_TERM, 80, 24)
    terms.exit(EDITOR_TERM)
    expect(seen.at(-1)).toStartWith("\x1bc")
    expect(seen.at(-1)).toContain("the editor closed, press Enter to open it again")
    terms.input(EDITOR_TERM, "x")
    expect(sent).toHaveLength(1)
    terms.input(EDITOR_TERM, "\r")
    expect(sent.at(-1)).toMatchObject({ t: "term.start", term: EDITOR_TERM })
  })

  it("starts a session when its first view is made", () => {
    const { terms, sent } = setup()
    terms.attach("node1", 90, 20)
    expect(sent).toEqual([{ t: "term.start", term: "node1", node: 1, cols: 90, rows: 20 }])
  })

  it("leaves the editor closed through the sandbox's updates and new views until Enter, as after a soft reset", () => {
    const { terms, sent, seen } = setup()
    terms.attach(EDITOR_TERM, 80, 24)
    // the reset kills Neovim, says the sandbox is ready again, and the dock makes its views again
    terms.exit(EDITOR_TERM)
    terms.sandbox(sandbox([1]))
    terms.attach(EDITOR_TERM, 80, 24)
    expect(sent).toHaveLength(1)
    expect(seen.at(-1)).toContain("the editor closed, press Enter to open it again")
    terms.input(EDITOR_TERM, "\r")
    expect(sent.at(-1)).toMatchObject({ t: "term.start", term: EDITOR_TERM })
  })

  it("opens an editor that exited again on the folder Open in the editor asks for", () => {
    const { terms, sent } = setup()
    terms.editorFolder("/root/lab/a")
    terms.start(EDITOR_TERM, 80, 24)
    terms.exit(EDITOR_TERM)
    terms.editorFolder("/root/lab/a")
    expect(sent.at(-1)).toEqual({ t: "term.start", term: EDITOR_TERM, node: 1, cols: 80, rows: 24, folder: "/root/lab/a" })
    terms.exit(EDITOR_TERM)
    terms.editorFolder("/root/lab/b")
    expect(sent.at(-1)).toEqual({ t: "term.start", term: EDITOR_TERM, node: 1, cols: 80, rows: 24, folder: "/root/lab/b" })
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
    terms.start(EDITOR_TERM, 80, 24)
    terms.data(EDITOR_TERM, "text")
    terms.clear(EDITOR_TERM)
    expect(terms.buffer(EDITOR_TERM)).toBe("")
    expect(seen.at(-1)).toBe("\x1b[H\x1b[2J\x1b[3J")
  })
})
