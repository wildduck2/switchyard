import { expect, it } from "bun:test"
import { STOPPED } from "@switchyard/kit/protocol"
import { failureFor, needFor } from "../requirement"

const running = (profile: string, n: number, memory = 2048) => ({
  ...STOPPED,
  phase: "ready" as const,
  profile,
  memory,
  nodes: Array.from({ length: n }, (_, i) => ({ n: i + 1, container: `c${i}`, phase: "ready" as const })),
})

it("decides what a lesson's requirement needs", () => {
  expect(needFor(null, running("docker", 1))).toEqual({ kind: "ok" })
  expect(needFor({ profile: "docker", nodes: 1 }, STOPPED)).toEqual({ kind: "start" })
  expect(needFor({ profile: "docker", nodes: 1 }, running("docker", 3))).toEqual({ kind: "ok" })
  expect(needFor({ profile: "docker", nodes: 3 }, running("docker", 1))).toEqual({ kind: "grow", add: 2 })
  expect(needFor({ profile: "linux", nodes: 1 }, running("docker", 1))).toEqual({ kind: "switch", from: "docker" })
})

it("asks for a recreate when a module needs more memory than the nodes have", () => {
  expect(needFor({ profile: "docker", nodes: 1, memory: 4096 }, running("docker", 1))).toEqual({ kind: "memory", memory: 4096 })
  expect(needFor({ profile: "docker", nodes: 1, memory: 1024 }, running("docker", 1))).toEqual({ kind: "ok" })
})

it("leaves a failed sandbox alone instead of starting it over and over", () => {
  expect(needFor({ profile: "docker", nodes: 1 }, { ...STOPPED, phase: "error", message: "boom" })).toEqual({ kind: "failed" })
})

it("names a failure until the sandbox fits, wherever it was started from", () => {
  expect(failureFor({ kind: "failed" }, null, "Preparing the Rust image failed (exit 1)")).toBe("Preparing the Rust image failed (exit 1)")
  expect(failureFor({ kind: "failed" }, null)).toBe("The sandbox could not start.")
  expect(failureFor({ kind: "start" }, "The sandbox did not answer in time.")).toBe("The sandbox did not answer in time.")
  expect(failureFor({ kind: "start" }, null)).toBeNull()
  // "Try again" in the dock or on the sandbox page started it, so a lesson's banner goes with it
  expect(failureFor({ kind: "ok" }, "The sandbox did not answer in time.")).toBeNull()
})
