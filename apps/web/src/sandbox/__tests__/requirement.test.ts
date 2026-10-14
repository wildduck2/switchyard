import { describe, expect, it } from "bun:test"
import { type AddonStatus, STOPPED } from "@switchyard/kit/protocol"
import { addonBanner, addonNeed, addonQuestion, failureFor, listOf, machineReq, needFor, sandboxName } from "../requirement"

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

describe("a lesson's add-ons", () => {
  const RUST = { profile: "linux", nodes: 1, addons: ["rust"] }
  const linux = (state: AddonStatus["state"], extra: { node?: number; version?: string; error?: string } = {}) => ({
    ...running("linux", 1),
    addons: [{ name: "rust", state, ...extra }],
  })

  it("asks for the ones the learner has not turned on, a stopped sandbox included", () => {
    expect(addonNeed(RUST, STOPPED, {})).toEqual({ kind: "missing", names: ["rust"] })
    expect(addonNeed(RUST, running("docker", 1), { linux: ["docker"] })).toEqual({ kind: "missing", names: ["rust"] })
    expect(addonNeed({ ...RUST, addons: ["docker", "rust"] }, STOPPED, { linux: ["docker"] })).toEqual({ kind: "missing", names: ["rust"] })
  })

  it("leaves a start to the machine, and waits while they go on a running one", () => {
    expect(addonNeed(RUST, STOPPED, { linux: ["rust"] })).toEqual({ kind: "ok" })
    expect(addonNeed(RUST, linux("waiting"), { linux: ["rust"] })).toEqual({ kind: "installing", names: ["rust"] })
    expect(addonNeed(RUST, linux("installing", { node: 1 }), { linux: ["rust"] })).toEqual({ kind: "installing", names: ["rust"] })
    expect(addonNeed(RUST, linux("ready", { version: "1.99.0" }), { linux: ["rust"] })).toEqual({ kind: "ok" })
  })

  it("shows a failed install instead of asking again, so it never turns on in a loop", () => {
    expect(addonNeed(RUST, linux("failed", { error: "boom" }), {})).toEqual({ kind: "failed", name: "rust", error: "boom" })
  })

  it("needs nothing for a lesson without add-ons", () => {
    expect(addonNeed({ profile: "linux", nodes: 1 }, STOPPED, {})).toEqual({ kind: "ok" })
    expect(addonNeed(null, STOPPED, {})).toEqual({ kind: "ok" })
  })

  it("starts the machine without them, since only the learner turns them on", () => {
    expect(machineReq({ profile: "linux", nodes: 2, memory: 4096, addons: ["rust"] })).toEqual({ profile: "linux", nodes: 2, memory: 4096 })
    expect(machineReq({ profile: "linux", nodes: 1, addons: ["rust"] })).toEqual({ profile: "linux", nodes: 1 })
    // the machine's need is the same with add-ons or without: they never ask for a start or a switch
    expect(needFor(RUST, running("linux", 1))).toEqual({ kind: "ok" })
    expect(needFor(RUST, STOPPED)).toEqual({ kind: "start" })
  })
})

describe("the words for add-ons", () => {
  const T = (n: string) => ({ docker: "Docker", rust: "Rust" })[n] ?? n

  it("lists titles the way a sentence does", () => {
    expect(listOf(["Rust"])).toBe("Rust")
    expect(listOf(["Docker", "Rust"])).toBe("Docker and Rust")
    expect(listOf(["Docker", "Go", "Rust"])).toBe("Docker, Go and Rust")
  })

  it("asks with each add-on's own description, which says its size", () => {
    expect(addonQuestion([{ title: "Rust", description: "Rust 1.99.0. About 2.4 GB on disk." }])).toEqual({
      title: "Turn on Rust?",
      text: "Rust 1.99.0. About 2.4 GB on disk. It stays on until you turn it off on the sandbox page.",
    })
    expect(
      addonQuestion([
        { title: "Docker", description: "D." },
        { title: "Rust", description: "R." },
      ]),
    ).toEqual({
      title: "Turn on Docker and Rust?",
      text: "D. R. They stay on until you turn them off on the sandbox page.",
    })
  })

  it("says what the lesson cannot check while they are off, going on, or failed", () => {
    const quiet = { declined: false, error: null }
    expect(addonBanner({ kind: "missing", names: ["rust"] }, quiet, T)).toBeNull()
    expect(addonBanner({ kind: "missing", names: ["rust"] }, { declined: true, error: null }, T)).toEqual({
      text: "This lesson uses Rust, which is off. Tasks that use it cannot be checked yet.",
      button: "Turn on Rust",
    })
    expect(addonBanner({ kind: "installing", names: ["docker", "rust"] }, quiet, T)).toEqual({
      text: "Turning on Docker and Rust. Tasks that use them can be checked once they are on.",
    })
    expect(addonBanner({ kind: "failed", name: "rust", error: "Installing Rust on node 2 failed (exit 100):\nE: Unable to fetch" }, quiet, T)).toEqual({
      text: "Rust did not turn on. Installing Rust on node 2 failed (exit 100). The sandbox page has the rest of its output.",
      button: "Try again",
    })
    expect(addonBanner({ kind: "missing", names: ["rust"] }, { declined: false, error: "The sandbox connection closed." }, T)).toEqual({
      text: "Rust did not turn on. The sandbox connection closed.",
      button: "Try again",
    })
    expect(addonBanner({ kind: "ok" }, { declined: true, error: "x" }, T)).toBeNull()
  })

  it("names a course's sandbox with its add-ons", () => {
    const P = [
      {
        name: "linux",
        title: "Linux",
        addons: [
          { name: "docker", title: "Docker" },
          { name: "rust", title: "Rust" },
        ],
      },
    ]
    expect(sandboxName({ profile: "linux", nodes: 1, addons: ["rust"] }, P)).toBe("Linux with Rust")
    expect(sandboxName({ profile: "linux", nodes: 1, addons: ["docker", "rust"] }, P)).toBe("Linux with Docker and Rust")
    expect(sandboxName({ profile: "linux", nodes: 1 }, P)).toBe("Linux")
    expect(sandboxName({ profile: "gone", nodes: 1 }, P)).toBe("gone")
    expect(sandboxName(null, P)).toBe("No sandbox")
  })
})
