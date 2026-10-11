import { expect, it } from "bun:test"
import { STOPPED } from "@switchyard/kit/protocol"
import { needFor } from "../requirement"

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
