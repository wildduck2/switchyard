import type { RunnerState } from "./runner-client"
import type { SandboxPhase } from "@switchyard/kit/protocol"
import { isLoopbackUrl, type Pairing } from "./runner-url"

/** the runner is connected and its sandbox is up */
export const sandboxReady = (s: RunnerState) => s.status === "connected" && s.sandbox.phase === "ready"

/** the sandbox is up and node `node` in it is running */
export const nodeReadyIn = (s: RunnerState, node: number) => sandboxReady(s) && s.sandbox.nodes.some((n) => n.n === node && n.phase === "ready")

/**
 * What the sandbox dock's body holds. The work, its terminals and the editor, shows only while the
 * sandbox is ready: a reset or a recreate takes it away and brings it back new, so a terminal starts
 * on a new shell and the editor loads again, on the token the sandbox has now. `progress` is a start
 * or a reset under way, or one that failed; `idle` is everything else.
 */
export function dockView(s: { status: RunnerState["status"]; sandbox: { phase: SandboxPhase } }): "work" | "progress" | "idle" {
  if (s.status !== "connected" || s.sandbox.phase === "stopped") return "idle"
  return s.sandbox.phase === "ready" ? "work" : "progress"
}

/**
 * What another tab's change to the saved pairing means for this one: pair with what it saved, as
 * when the learner opened the runner's pair link in a new tab; forget the runner, as when they told
 * that tab to; or nothing, when this tab has it already.
 */
export function pairingChange(mine: Pairing | null, theirs: Pairing | null): "pair" | "unpair" | null {
  if (!theirs) return mine ? "unpair" : null
  return mine?.token === theirs.token && mine.url === theirs.url ? null : "pair"
}

/**
 * Whether a pair link waits for the learner's yes. A runner on another machine would get this
 * browser's terminals, so a link to one asks first, unless it is the runner the page has already.
 */
export const asksFirst = (link: Pairing, saved: Pairing | null) => !isLoopbackUrl(link.url) && saved?.url !== link.url
