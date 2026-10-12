import { describe as group, expect, it } from "bun:test"

import type { RunnerState } from "../runner-client"
import { describe } from "../sandbox-status"

const state = (over: Partial<RunnerState> & { phase?: RunnerState["sandbox"]["phase"] }): RunnerState => ({
  status: over.status ?? "connected",
  port: 7681,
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
