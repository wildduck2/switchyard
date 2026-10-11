import { describe, expect, it } from "bun:test"

import type { RunnerState } from "../runner-client"
import { nodeReadyIn, sandboxReady } from "../runner-state"

const state = (over: Partial<RunnerState> & { phase?: RunnerState["sandbox"]["phase"]; nodes?: RunnerState["sandbox"]["nodes"] }): RunnerState => ({
  status: over.status ?? "connected",
  port: 7681,
  paired: true,
  profiles: [],
  logs: [],
  sandbox: { phase: over.phase ?? "ready", profile: "docker", nodes: over.nodes ?? [], ports: [] },
})

describe("sandboxReady", () => {
  it("needs the runner connected and the sandbox ready", () => {
    expect(sandboxReady(state({}))).toBe(true)
    expect(sandboxReady(state({ phase: "starting" }))).toBe(false)
    expect(sandboxReady(state({ status: "offline" }))).toBe(false)
  })
})

describe("nodeReadyIn", () => {
  const nodes = [
    { n: 1, phase: "ready" },
    { n: 2, phase: "starting" },
  ] as RunnerState["sandbox"]["nodes"]

  it("needs the sandbox ready and that node in it ready", () => {
    expect(nodeReadyIn(state({ nodes }), 1)).toBe(true)
    expect(nodeReadyIn(state({ nodes }), 2)).toBe(false)
    expect(nodeReadyIn(state({ nodes }), 3)).toBe(false)
    expect(nodeReadyIn(state({ nodes, phase: "resetting" }), 1)).toBe(false)
  })
})
