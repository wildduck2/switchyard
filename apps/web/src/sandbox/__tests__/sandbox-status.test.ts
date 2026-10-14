import { describe as group, expect, it } from "bun:test"

import type { RunnerState } from "../runner-client"
import { describe } from "../sandbox-status"

const state = (over: Partial<RunnerState> & { phase?: RunnerState["sandbox"]["phase"] }): RunnerState => ({
  status: over.status ?? "connected",
  url: over.url ?? "http://127.0.0.1:7681",
  paired: true,
  profiles: [],
  wanted: {},
  logs: [],
  sandbox: { phase: over.phase ?? "ready", profile: "linux", nodes: [], ports: [] },
})

group("describe's word", () => {
  it("names the runner's state when there is no sandbox to speak of", () => {
    expect(describe(state({ status: "unpaired" })).word).toBe("Not set up")
    expect(describe(state({ status: "denied" })).word).toBe("Refused")
    expect(describe(state({ status: "offline" })).word).toBe("Offline")
    expect(describe(state({ status: "connecting" })).word).toBe("Connecting")
    expect(describe(state({ status: "blocked" })).word).toBe("Blocked")
  })

  it("names the runner by the host it is looked for at", () => {
    expect(describe(state({ status: "offline" })).detail).toBe("Nothing answers on 127.0.0.1:7681. Is the runner running?")
    expect(describe(state({ status: "connecting", url: "http://192.168.1.28:4839" })).detail).toBe("Looking for the runner on 192.168.1.28:4839")
  })

  it("says why a runner the browser will not reach is blocked, and what to do", () => {
    const d = describe(state({ status: "blocked", url: "http://192.168.1.28:4839" }))
    expect(d).toMatchObject({ tone: "bad", label: "Runner blocked" })
    expect(d.detail).toContain("http://192.168.1.28:4839")
    expect(d.detail).toContain("--tls-cert")
  })

  it("names the sandbox's phase once the runner answers", () => {
    expect(describe(state({ phase: "ready" })).word).toBe("Ready")
    expect(describe(state({ phase: "error" })).word).toBe("Failed")
    expect(describe(state({ phase: "stopped" })).word).toBe("Stopped")
    expect(describe(state({ phase: "resetting" })).word).toBe("Resetting")
    expect(describe(state({ phase: "building" })).word).toBe("Starting")
    expect(describe(state({ phase: "starting" })).word).toBe("Starting")
  })
})
