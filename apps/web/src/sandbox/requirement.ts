import type { SandboxInfo, SandboxReq } from "@switchyard/kit/protocol"

/** what the running sandbox lacks for a lesson's requirement */
export type Need =
  | { kind: "ok" }
  | { kind: "start" }
  | { kind: "switch"; from: string }
  | { kind: "grow"; add: number }
  | { kind: "memory"; memory: number }
  /** the last start failed; starting again is the learner's call */
  | { kind: "failed" }

export function needFor(req: SandboxReq | null, sb: SandboxInfo): Need {
  if (!req) return { kind: "ok" }
  if (sb.phase === "error") return { kind: "failed" }
  if (sb.phase === "stopped" || !sb.profile) return { kind: "start" }
  if (sb.profile !== req.profile) return { kind: "switch", from: sb.profile }
  if (req.memory && (sb.memory ?? 0) < req.memory) return { kind: "memory", memory: req.memory }
  const add = req.nodes - sb.nodes.length
  return add > 0 ? { kind: "grow", add } : { kind: "ok" }
}

/**
 * The failure a lesson's banner names: the gate's own request's error, or the runner's failed
 * start. Nothing once the sandbox fits the lesson, wherever it was started again from.
 */
export function failureFor(need: Need, error: string | null, message?: string): string | null {
  if (need.kind === "ok") return null
  return error ?? (need.kind === "failed" ? (message ?? "The sandbox could not start.") : null)
}
