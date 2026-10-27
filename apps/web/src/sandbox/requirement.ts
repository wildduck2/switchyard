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

/** what a lesson's add-ons lack */
export type AddonNeed =
  | { kind: "ok" }
  /** not in the sandbox's set yet: the gate asks the runner for them with the rest of the lesson's sandbox */
  | { kind: "missing"; names: string[] }
  /** on their way into a running sandbox */
  | { kind: "installing"; names: string[] }
  /** the last install of one failed, and it is out of the set again */
  | { kind: "failed"; name: string; error: string }

/**
 * A lesson's add-ons against the sandbox's set for its profile and the running sandbox. A failed
 * one comes first, so a failure shows instead of installing again in a loop. Missing ones go with
 * the lesson's start, so a start builds them into the sandbox's image. The status of an add-on is
 * the sandbox's, whatever profile runs: names are unique.
 */
export function addonNeed(req: SandboxReq | null, sb: SandboxInfo, wanted: Record<string, string[]>): AddonNeed {
  const names = req?.addons ?? []
  if (!req || !names.length) return { kind: "ok" }
  const status = (name: string) => sb.addons?.find((a) => a.name === name)
  for (const name of names) {
    const a = status(name)
    if (a?.state === "failed") return { kind: "failed", name, error: a.error ?? "" }
  }
  const want = wanted[req.profile] ?? []
  const missing = names.filter((n) => !want.includes(n))
  if (missing.length) return { kind: "missing", names: missing }
  // a start in progress shows its own stages; a running sandbox of the profile gets them live
  if (sb.phase !== "ready" || sb.profile !== req.profile) return { kind: "ok" }
  const coming = names.filter((n) => status(n)?.state !== "ready")
  return coming.length ? { kind: "installing", names: coming } : { kind: "ok" }
}

/** "Rust", "Docker and Rust", "Docker, Go and Rust" */
export function listOf(titles: readonly string[]): string {
  return titles.length < 2 ? (titles[0] ?? "") : `${titles.slice(0, -1).join(", ")} and ${titles[titles.length - 1]}`
}

/** an error's first line, as a sentence: the runner's add-on errors go on with the install's output */
export const firstLine = (s: string) => s.split("\n")[0].replace(/:$/, ".")

/**
 * The line over a lesson for its add-ons, and its button: none while they are in, or while the
 * gate's request for them is on its way.
 */
export function addonBanner(need: AddonNeed, error: string | null, title: (name: string) => string): { text: string; button?: string } | null {
  if (need.kind === "ok") return null
  if (need.kind === "failed")
    return { text: `${title(need.name)} did not install. ${firstLine(need.error)} The sandbox page has the rest of its output.`, button: "Try again" }
  const names = listOf(need.names.map(title))
  if (error) return { text: `${names} did not install. ${error}`, button: "Try again" }
  if (need.kind === "missing") return null
  const one = need.names.length === 1
  return { text: `Installing ${names} for this lesson. Tasks that use ${one ? "it" : "them"} can be checked once ${one ? "it is" : "they are"} in.` }
}

/** a requirement's sandbox as the site names it: "Linux with Rust" */
export function sandboxName(
  req: SandboxReq | null,
  profiles: readonly { name: string; title: string; addons?: readonly { name: string; title: string }[] }[],
): string {
  if (!req) return "No sandbox"
  const p = profiles.find((x) => x.name === req.profile)
  const addons = (req.addons ?? []).map((n) => p?.addons?.find((a) => a.name === n)?.title ?? n)
  const title = p?.title ?? req.profile
  return addons.length ? `${title} with ${listOf(addons)}` : title
}
