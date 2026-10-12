/**
 * The sandbox page's steps, pure: which step the learner is on, how long a start's stages take,
 * and the page's address from a lesson, which carries the lesson's sandbox and the way back.
 */
import type { SandboxPhase, SandboxReq, SetupStep } from "@switchyard/kit/protocol"

import { clock } from "@/lib/time"
import type { RunnerState } from "./runner-client"

export type StepState = SetupStep["state"]

/** the sandbox page's three steps: start the runner, pair this browser, start the sandbox */
export interface SetupView {
  runner: StepState
  pair: StepState
  sandbox: StepState
}

/**
 * Where the learner is in the three steps. Unpaired, the first two are both to do, since the
 * runner prints the code the second needs. Paired but not answered, the runner is what to start,
 * and it stays so while the page retries. A runner that refused the pairing was reached, so only
 * the pairing failed. Connected, the sandbox's own phase decides the last.
 */
export function setupView(s: { status: RunnerState["status"]; sandbox: { phase: SandboxPhase } }): SetupView {
  if (s.status === "unpaired") return { runner: "active", pair: "active", sandbox: "waiting" }
  if (s.status === "denied") return { runner: "done", pair: "failed", sandbox: "waiting" }
  if (s.status !== "connected") return { runner: "active", pair: "done", sandbox: "waiting" }
  const p = s.sandbox.phase
  return { runner: "done", pair: "done", sandbox: p === "ready" ? "done" : p === "error" ? "failed" : "active" }
}

/**
 * How long a stage took, or has taken so far, as m:ss; nothing for one not started. The runner
 * and the page share the machine, so the runner's clock and `now` agree.
 */
export function stepTime(s: SetupStep, now: number): string | undefined {
  return s.startedAt === undefined ? undefined : clock((s.endedAt ?? now) - s.startedAt)
}

/** a lesson or an exam, by its address in the site: the only place the sandbox page leads back to */
const BACK = /^#\/learn\/[\w-]+\/[\w-]+\/[\w-]+$/

/** the sandbox page, set up for a lesson's sandbox, with the way back to `back`, the lesson's address */
export function lessonSandboxHref(req: SandboxReq | null | undefined, back: string): string {
  if (!req) return "#/sandbox"
  const q = new URLSearchParams({ profile: req.profile, nodes: String(req.nodes) })
  if (req.memory) q.set("memory", String(req.memory))
  if (BACK.test(back)) q.set("back", back)
  return `#/sandbox?${q}`
}

/** the sandbox a lesson asked the page for, or null when the query names none or names it wrong: the runner's own limits */
export function sandboxReqFromQuery(q: URLSearchParams): SandboxReq | null {
  const profile = q.get("profile") ?? ""
  const nodes = Number(q.get("nodes") ?? "1")
  const memory = q.has("memory") ? Number(q.get("memory")) : undefined
  if (!/^[a-z][a-z0-9-]*$/.test(profile)) return null
  if (!Number.isInteger(nodes) || nodes < 1 || nodes > 9) return null
  if (memory !== undefined && (!Number.isInteger(memory) || memory < 128 || memory > 65_536)) return null
  return memory === undefined ? { profile, nodes } : { profile, nodes, memory }
}

/** the lesson the page was opened from: always an address inside the site, never a link elsewhere */
export function backHref(q: URLSearchParams): string | null {
  const b = q.get("back")
  return b && BACK.test(b) ? b : null
}
