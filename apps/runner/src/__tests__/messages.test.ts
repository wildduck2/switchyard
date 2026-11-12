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

  it("opens a shell on its own node only, with nothing but its size", () => {
    expect(p(j({ t: "term.start", term: "editor", node: 1, cols: 80, rows: 24 }))).toBeNull()
    expect(p(j({ t: "term.start", term: "node1", node: 2, cols: 80, rows: 24 }))).toBeNull()
    expect(p(j({ t: "term.start", term: "node1", node: 1, cols: 80, rows: 24, folder: "/root/lab/a" }))).toEqual({
      t: "term.start",
      term: "node1",
      node: 1,
      cols: 80,
      rows: 24,
    })
  })

  it("opens the user's shell only, whatever account is asked for: root is sudo away in it", () => {
    expect(p(j({ t: "term.start", term: "node1-root", node: 1, cols: 80, rows: 24 }))).toBeNull()
    expect(p(j({ t: "term.start", term: "node1", node: 1, as: "root", cols: 80, rows: 24 }))).toEqual({
      t: "term.start",
      term: "node1",
      node: 1,
      cols: 80,
      rows: 24,
    })
  })

  it("opens the shell a lesson names in a terminal of its own, named for it", () => {
    expect(p(j({ t: "term.start", term: "node1-bash", node: 1, cols: 80, rows: 24, shell: "bash" }))).toEqual({
      t: "term.start",
      term: "node1-bash",
      node: 1,
      cols: 80,
      rows: 24,
      shell: "bash",
    })
    for (const m of [{ term: "node1", shell: "bash" }, { term: "node1-bash" }, { term: "node1-bash", shell: "zsh" }, { term: "node1-x", shell: "/bin/x" }])
      expect(p(j({ t: "term.start", node: 1, cols: 80, rows: 24, ...m }))).toBeNull()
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
  it("takes a profile's add-ons by name, as a set to have or in a start's request", () => {
    expect(p(j({ t: "addons", id: 7, profile: "linux", addons: ["docker", "rust"] }))).toEqual({
      t: "addons",
      id: 7,
      profile: "linux",
      addons: ["docker", "rust"],
    })
    expect(p(j({ t: "addons", id: 7, profile: "linux", addons: [] }))).toEqual({ t: "addons", id: 7, profile: "linux", addons: [] })
    expect(p(j({ t: "sandbox.ensure", id: 1, req: { profile: "linux", nodes: 1, addons: ["rust"] } }))).toEqual({
      t: "sandbox.ensure",
      id: 1,
      req: { profile: "linux", nodes: 1, addons: ["rust"] },
    })
    for (const addons of ["docker", [1], ["Docker"], ["a b"], ["../x"]]) {
      expect(p(j({ t: "addons", id: 7, profile: "linux", addons }))).toBeNull()
      expect(p(j({ t: "sandbox.ensure", id: 1, req: { profile: "linux", nodes: 1, addons } }))).toBeNull()
    }
    expect(p(j({ t: "addons", id: 7, profile: "Linux", addons: [] }))).toBeNull()
  })
})
