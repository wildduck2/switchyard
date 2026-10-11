import type { RunnerState } from "./runner-client"

/** the runner is connected and its sandbox is up */
export const sandboxReady = (s: RunnerState) => s.status === "connected" && s.sandbox.phase === "ready"

/** the sandbox is up and node `node` in it is running */
export const nodeReadyIn = (s: RunnerState, node: number) => sandboxReady(s) && s.sandbox.nodes.some((n) => n.n === node && n.phase === "ready")
