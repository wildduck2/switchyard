import { describe, expect, it } from "bun:test"

import type { SandboxPhase } from "@switchyard/kit/protocol"
import type { RunnerState } from "../runner-client"
import { backHref, lessonSandboxHref, sandboxReqFromQuery, setupView, stepTime } from "../setup"

const at = (status: RunnerState["status"], phase: SandboxPhase = "stopped") => {
  const v = setupView({ status, sandbox: { phase } })
  return `${v.runner} ${v.pair} ${v.sandbox}`
}

describe("setupView", () => {
  it("opens the step the learner is on, for every state of the runner", () => {
    expect(at("unpaired")).toBe("active active waiting")
    expect(at("connecting")).toBe("active done waiting")
    expect(at("offline")).toBe("active done waiting")
    expect(at("denied")).toBe("done failed waiting")
    expect(at("connected")).toBe("done done active")
    for (const phase of ["building", "starting", "resetting"] as const) expect(at("connected", phase)).toBe("done done active")
    expect(at("connected", "ready")).toBe("done done done")
    expect(at("connected", "error")).toBe("done done failed")
  })
})

describe("stepTime", () => {
  const T0 = 1_700_000_000_000

  it("is a stage's time as m:ss, rounded up, and the time so far for the one under way", () => {
    expect(stepTime({ id: "pull", label: "", state: "done", startedAt: T0, endedAt: T0 + 60_500 }, T0 + 99_000)).toBe("1:01")
    expect(stepTime({ id: "build:rust", label: "", state: "active", startedAt: T0 }, T0 + 5_200)).toBe("0:06")
    expect(stepTime({ id: "node:1", label: "", state: "waiting" }, T0)).toBeUndefined()
  })
})

describe("the sandbox page from a lesson", () => {
  const LESSON = "#/learn/rust/getting-started/the-editor"
  const queryOf = (href: string) => new URLSearchParams(href.split("?")[1] ?? "")

  it("carries the lesson's sandbox there, and the way back", () => {
    const href = lessonSandboxHref({ profile: "rust", nodes: 1, memory: 3072 }, LESSON)
    expect(href.startsWith("#/sandbox?")).toBe(true)
    expect(sandboxReqFromQuery(queryOf(href))).toEqual({ profile: "rust", nodes: 1, memory: 3072 })
    expect(backHref(queryOf(href))).toBe(LESSON)
  })

  it("is the bare page outside a lesson's sandbox", () => {
    expect(lessonSandboxHref(undefined, LESSON)).toBe("#/sandbox")
    expect(lessonSandboxHref(null, LESSON)).toBe("#/sandbox")
  })

  it("never leads back anywhere but a lesson or an exam of the site", () => {
    const back = (b: string) => backHref(new URLSearchParams({ profile: "rust", back: b }))
    for (const bad of ["javascript:alert(1)", "https://example.com/#/learn/a/b/c", "//example.com", "#/learn/rust", "#/learn/rust/m/l?x=1", "#/sandbox"])
      expect(back(bad)).toBeNull()
    expect(back("#/learn/docker/compose/exam")).toBe("#/learn/docker/compose/exam")
    expect(queryOf(lessonSandboxHref({ profile: "rust", nodes: 1 }, "#/learn/rust")).has("back")).toBe(false)
  })

  it("takes no sandbox from a query that names it wrong", () => {
    const req = (o: Record<string, string>) => sandboxReqFromQuery(new URLSearchParams(o))
    expect(req({})).toBeNull()
    expect(req({ profile: "Rust" })).toBeNull()
    for (const nodes of ["0", "10", "1.5", "two", ""]) expect(req({ profile: "rust", nodes })).toBeNull()
    for (const memory of ["64", "70000", "2048.5", ""]) expect(req({ profile: "rust", memory })).toBeNull()
    expect(req({ profile: "rust" })).toEqual({ profile: "rust", nodes: 1 })
  })

  it("carries the lesson's add-ons there", () => {
    const href = lessonSandboxHref({ profile: "linux", nodes: 1, addons: ["rust"] }, LESSON)
    expect(href.startsWith("#/sandbox?profile=linux&nodes=1&addons=rust&back=")).toBe(true)
    expect(sandboxReqFromQuery(queryOf(href))).toEqual({ profile: "linux", nodes: 1, addons: ["rust"] })
    expect(sandboxReqFromQuery(new URLSearchParams({ profile: "linux", addons: "rust,docker,rust" }))).toEqual({
      profile: "linux",
      nodes: 1,
      addons: ["docker", "rust"],
    })
    expect(sandboxReqFromQuery(new URLSearchParams({ profile: "linux", addons: "" }))).toEqual({ profile: "linux", nodes: 1 })
  })

  it("takes no sandbox from add-ons named wrong", () => {
    expect(sandboxReqFromQuery(new URLSearchParams({ profile: "linux", addons: "Rust" }))).toBeNull()
    expect(sandboxReqFromQuery(new URLSearchParams({ profile: "linux", addons: "rust;rm" }))).toBeNull()
    expect(sandboxReqFromQuery(new URLSearchParams({ profile: "linux", addons: Array.from({ length: 33 }, (_, i) => `a${i}`).join(",") }))).toBeNull()
  })
})
