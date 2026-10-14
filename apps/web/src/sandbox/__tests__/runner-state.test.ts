import { describe, expect, it } from "bun:test"

import type { RunnerState } from "../runner-client"
import { asksFirst, dockView, nodeReadyIn, pairingChange, sandboxReady } from "../runner-state"

const state = (over: Partial<RunnerState> & { phase?: RunnerState["sandbox"]["phase"]; nodes?: RunnerState["sandbox"]["nodes"] }): RunnerState => ({
  status: over.status ?? "connected",
  url: "http://127.0.0.1:7681",
  paired: true,
  profiles: [],
  wanted: {},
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

describe("dockView", () => {
  // the frame and the terminals live in the work view, so a reset takes them away and brings them back new:
  // a terminal on a new shell, and VS Code loaded again on the token the sandbox has now
  it("holds the work only while the sandbox is ready", () => {
    expect(dockView(state({}))).toBe("work")
    for (const phase of ["resetting", "building", "starting", "error"] as const) expect(dockView(state({ phase }))).toBe("progress")
    expect(dockView(state({ phase: "stopped" }))).toBe("idle")
    expect(dockView(state({ status: "offline", phase: "resetting" }))).toBe("idle")
  })
})

describe("pairingChange", () => {
  const a = { url: "http://127.0.0.1:4839", token: "aaaa" }

  it("pairs this tab with what another tab saved, and forgets what another tab forgot", () => {
    expect(pairingChange(null, a)).toBe("pair")
    expect(pairingChange(a, { ...a, token: "bbbb" })).toBe("pair")
    expect(pairingChange(a, { ...a, url: "http://192.168.1.28:4839" })).toBe("pair")
    expect(pairingChange(a, { ...a })).toBeNull()
    expect(pairingChange(a, null)).toBe("unpair")
    expect(pairingChange(null, null)).toBeNull()
  })
})

describe("asksFirst", () => {
  const link = (url: string) => ({ url, token: "bbbb" })

  it("pairs a link to a runner on this machine at once", () => {
    expect(asksFirst(link("http://127.0.0.1:4839"), null)).toBe(false)
    expect(asksFirst(link("http://localhost:4840"), { url: "http://192.168.1.28:4839", token: "aaaa" })).toBe(false)
  })

  it("asks before a link sends this browser's terminals to another machine, unless that runner is the one it has", () => {
    expect(asksFirst(link("http://192.168.1.28:4839"), null)).toBe(true)
    expect(asksFirst(link("https://sandbox.example.com"), { url: "http://127.0.0.1:4839", token: "aaaa" })).toBe(true)
    expect(asksFirst(link("http://192.168.1.28:4839"), { url: "http://192.168.1.28:4839", token: "aaaa" })).toBe(false)
  })
})
