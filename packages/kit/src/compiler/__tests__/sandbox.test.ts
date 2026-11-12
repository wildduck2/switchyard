import { describe, expect, it } from "bun:test"

import { mergeSandbox, parseSandboxSpec } from "../sandbox"

const P = new Map([["docker", { nodes: { max: 3 } }]])
const course = { profile: "docker", nodes: 1 }

describe("sandbox requirements", () => {
  it("merges lesson over module over course", () => {
    expect(mergeSandbox(course, undefined, P, "f", 1)).toEqual(course)
    expect(mergeSandbox(course, { nodes: 3 }, P, "f", 1)).toEqual({ profile: "docker", nodes: 3 })
    expect(mergeSandbox(course, { memory: 4096 }, P, "f", 1)).toEqual({ profile: "docker", nodes: 1, memory: 4096 })
    expect(mergeSandbox({ ...course, memory: 4096 }, { nodes: 2 }, P, "f", 1)).toEqual({ profile: "docker", nodes: 2, memory: 4096 })
    expect(mergeSandbox(course, "none", P, "f", 1)).toBeNull()
    expect(mergeSandbox(null, { profile: "docker" }, P, "f", 1)).toEqual({ profile: "docker", nodes: 1 })
    expect(mergeSandbox(null, undefined, P, "f", 1)).toBeNull()
  })
  it("rejects unknown profiles, too many nodes and a missing profile", () => {
    expect(() => mergeSandbox(null, { profile: "k8s" }, P, "f", 4)).toThrow(/f:4: unknown sandbox profile "k8s"/)
    expect(() => mergeSandbox(course, { nodes: 4 }, P, "f", 4)).toThrow(/at most 3 nodes/)
    expect(() => mergeSandbox(null, { nodes: 2 }, P, "f", 4)).toThrow(/needs a profile/)
  })
  it("parses specs", () => {
    expect(parseSandboxSpec("none", "f", 1)).toBe("none")
    expect(parseSandboxSpec(undefined, "f", 1)).toBeUndefined()
    expect(parseSandboxSpec({ profile: "docker", nodes: 2, memory: 4096 }, "f", 1)).toEqual({ profile: "docker", nodes: 2, memory: 4096 })
    expect(() => parseSandboxSpec({ nodes: 0 }, "f", 1)).toThrow(/nodes/)
    expect(() => parseSandboxSpec({ memory: 64 }, "f", 1)).toThrow(/memory/)
    expect(() => parseSandboxSpec({ image: "x" }, "f", 1)).toThrow(/unknown key "image"/)
    expect(() => parseSandboxSpec("docker", "f", 1)).toThrow(/none/)
  })
  const L = new Map([
    ["linux", { nodes: { max: 3 }, addons: [{ name: "docker" }, { name: "rust" }] }],
    ["docker", { nodes: { max: 3 } }],
  ])
  it("adds add-ons up down the levels, sorted, on the same profile", () => {
    const c = mergeSandbox(null, { profile: "linux", addons: ["rust"] }, L, "f", 1)
    expect(c).toEqual({ profile: "linux", nodes: 1, addons: ["rust"] })
    expect(mergeSandbox(c, { addons: ["docker", "rust"] }, L, "f", 2)).toEqual({ profile: "linux", nodes: 1, addons: ["docker", "rust"] })
    expect(mergeSandbox(c, { nodes: 2 }, L, "f", 2)).toEqual({ profile: "linux", nodes: 2, addons: ["rust"] })
  })
  it("starts again from a profile a level switches to", () => {
    const c = mergeSandbox(null, { profile: "linux", addons: ["rust"] }, L, "f", 1)
    expect(mergeSandbox(c, { profile: "docker" }, L, "f", 2)).toEqual({ profile: "docker", nodes: 1 })
  })
  it("refuses an add-on the profile does not have", () => {
    expect(() => mergeSandbox(null, { profile: "linux", addons: ["go"] }, L, "f", 3)).toThrow('f:3: "linux" has no add-on "go". Known: docker, rust')
    expect(() => mergeSandbox(null, { profile: "docker", addons: ["rust"] }, L, "f", 3)).toThrow('"docker" has no add-on "rust". Known: none')
  })
  it("parses a list of add-on names", () => {
    expect(parseSandboxSpec({ profile: "linux", addons: ["rust"] }, "f", 1)).toEqual({ profile: "linux", addons: ["rust"] })
    expect(() => parseSandboxSpec({ addons: "rust" }, "f", 1)).toThrow('"addons" must be a list of add-on names such as [rust]')
    expect(() => parseSandboxSpec({ addons: ["Rust"] }, "f", 1)).toThrow('"addons"')
  })
  it("passes a shell down the levels of one profile", () => {
    const c = mergeSandbox(null, { profile: "linux", shell: "bash" }, L, "f", 1)
    expect(c).toEqual({ profile: "linux", nodes: 1, shell: "bash" })
    expect(mergeSandbox(c, { nodes: 2 }, L, "f", 2)).toEqual({ profile: "linux", nodes: 2, shell: "bash" })
    expect(mergeSandbox(c, { shell: "zsh" }, L, "f", 2)).toEqual({ profile: "linux", nodes: 1, shell: "zsh" })
  })
  it("drops the shell when a level switches profile", () => {
    const c = mergeSandbox(null, { profile: "linux", shell: "bash" }, L, "f", 1)
    expect(mergeSandbox(c, { profile: "docker" }, L, "f", 2)).not.toHaveProperty("shell")
  })
  it("takes a shell's name, not a path or an account", () => {
    expect(parseSandboxSpec({ shell: "bash" }, "f", 1)).toEqual({ shell: "bash" })
    for (const bad of ["/bin/bash", "root", "Bash", 1])
      expect(() => parseSandboxSpec({ shell: bad }, "f", 1)).toThrow('sandbox: "shell" must be a shell name such as bash')
  })
})
