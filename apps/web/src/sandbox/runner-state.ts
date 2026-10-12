import type { RunnerState } from "./runner-client"
import type { SandboxPhase } from "@switchyard/kit/protocol"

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
