import { describe, expect, it } from "bun:test"

import { parseClientMsg as p } from "../messages"

const j = (o: unknown) => JSON.stringify(o)

describe("parseClientMsg", () => {
  it("accepts well-formed messages", () => {
    expect(p(j({ t: "hello", token: "abc", protocol: 2 }))).toEqual({ t: "hello", token: "abc", protocol: 2 })
    expect(p(j({ t: "sandbox.ensure", id: 1, req: { profile: "docker", nodes: 3 }, replace: true }))).toMatchObject({ req: { profile: "docker", nodes: 3 } })
    expect(p(j({ t: "term.start", term: "node2", node: 2, cols: 80, rows: 24 }))).toMatchObject({ node: 2 })
    expect(p(j({ t: "exec", id: 4, cmd: "true" }))).toEqual({ t: "exec", id: 4, cmd: "true" })
    expect(p(j({ t: "write", id: 5, path: "/a", content: "x", mode: 0o755, node: 1 }))).toMatchObject({ mode: 493 })
    expect(p(Buffer.from(j({ t: "reset", id: 6, mode: "hard" })))).toEqual({ t: "reset", id: 6, mode: "hard" })
  })

  it("takes the editor on node 1, and a folder for the editor only", () => {
    const m = { t: "term.start" as const, term: "editor", node: 1, cols: 80, rows: 24, folder: "/root/lab/minigrep" }
    expect(p(j(m))).toEqual(m)
    expect(p(j({ ...m, folder: undefined }))).toEqual({ t: "term.start", term: "editor", node: 1, cols: 80, rows: 24 })
    for (const bad of [
      { ...m, node: 2 },
      { ...m, folder: "lab/minigrep" },
      { ...m, term: "node1" },
      { ...m, folder: 5 },
      { ...m, folder: "/root/lab/\0x" },
      { ...m, folder: `/${"a".repeat(4096)}` },
    ])
      expect(p(j(bad))).toBeNull()
  })

  it("drops unknown keys", () => {
    expect(p(j({ t: "term.close", term: "node1", extra: 1 }))).toEqual({ t: "term.close", term: "node1" })
    expect(p(j({ t: "sandbox.ensure", id: 1, req: { profile: "docker", nodes: 1, image: "evil" } }))).toEqual({
      t: "sandbox.ensure",
      id: 1,
      req: { profile: "docker", nodes: 1 },
    })
  })

  it("rejects junk", () => {
    for (const bad of [
      "not json",
      j(null),
      j([]),
      j({ t: "nope" }),
      j({ t: "exec", id: "1", cmd: "x" }),
      j({ t: "exec", id: 1 }),
      j({ t: "exec", id: -1, cmd: "x" }),
      j({ t: "exec", id: 1, cmd: "x", node: 0 }),
      j({ t: "exec", id: 1, cmd: "x", node: 1.5 }),
      j({ t: "exec", id: 1, cmd: "x", node: 99 }),
      j({ t: "exec", id: 1, cmd: "x", timeoutMs: 0 }),
      j({ t: "exec", id: 1, cmd: "x", timeoutMs: 300_001 }),
      j({ t: "term.start", term: "shell", node: 1, cols: 80, rows: 24 }),
      j({ t: "term.start", term: "node1", node: 2, cols: 80, rows: 24 }),
      j({ t: "term.resize", term: "node1", cols: 1e9, rows: 24 }),
      j({ t: "term.input", term: "node1", data: 5 }),
      j({ t: "sandbox.ensure", id: 1, req: { profile: "../x", nodes: 1 } }),
      j({ t: "sandbox.ensure", id: 1, req: { profile: "docker", nodes: 0 } }),
      j({ t: "sandbox.ensure", id: 1, req: { profile: "docker", nodes: 1, memory: 64 } }),
      j({ t: "reset", id: 1, mode: "nuke" }),
      j({ t: "write", id: 1, path: "relative", content: "" }),
      j({ t: "write", id: 1, path: "/a", content: "", mode: 0o10000 }),
    ])
      expect(p(bad)).toBeNull()
  })
})
