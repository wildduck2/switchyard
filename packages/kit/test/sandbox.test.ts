import { describe, expect, it } from "bun:test"

import { mergeSandbox, parseSandboxSpec } from "../src/compiler/sandbox"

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
})
