import { ADDON_NAME } from "../addon"
import { MAX_NODES } from "../profile"
import { isShell, type SandboxReq } from "../protocol"
import type { Check, SandboxSpec } from "../types"
import { ContentError } from "./errors"
import type { Obj } from "./yaml"

/** what the compiler needs to know about each profile in sandboxes/ */
export type ProfileLimits = ReadonlyMap<string, { nodes: { max: number }; addons?: readonly { name: string }[] }>

const KEYS = new Set(["profile", "nodes", "memory", "addons", "shell"])
const whole = (v: unknown, min: number, max: number): v is number => typeof v === "number" && Number.isInteger(v) && v >= min && v <= max

export function parseSandboxSpec(v: unknown, file: string, line: number | null): SandboxSpec | undefined {
  if (v === undefined || v === null) return undefined
  if (v === "none") return "none"
  if (typeof v !== "object" || Array.isArray(v)) throw new ContentError(file, line, `sandbox must be "none" or a mapping like { profile: linux, nodes: 1 }`)
  const o = v as Obj
  for (const k of Object.keys(o)) if (!KEYS.has(k)) throw new ContentError(file, line, `sandbox: unknown key "${k}"`)
  const spec: Exclude<SandboxSpec, "none"> = {}
  if (o.profile !== undefined) {
    if (typeof o.profile !== "string" || !/^[a-z][a-z0-9-]*$/.test(o.profile))
      throw new ContentError(file, line, `sandbox: "profile" must be a profile name such as docker`)
    spec.profile = o.profile
  }
  if (o.nodes !== undefined) {
    if (!whole(o.nodes, 1, MAX_NODES)) throw new ContentError(file, line, `sandbox: "nodes" must be a whole number from 1 to ${MAX_NODES}`)
    spec.nodes = o.nodes
  }
  if (o.memory !== undefined) {
    if (!whole(o.memory, 128, 65_536)) throw new ContentError(file, line, `sandbox: "memory" must be a whole number of MiB from 128 to 65536`)
    spec.memory = o.memory
  }
  if (o.addons !== undefined) {
    if (!Array.isArray(o.addons) || !o.addons.every((x) => typeof x === "string" && ADDON_NAME.test(x)))
      throw new ContentError(file, line, `sandbox: "addons" must be a list of add-on names such as [rust]`)
    spec.addons = o.addons as string[]
  }
  if (o.shell !== undefined) {
    if (!isShell(o.shell)) throw new ContentError(file, line, `sandbox: "shell" must be a shell name such as bash`)
    spec.shell = o.shell
  }
  return spec
}

/** lesson over module over course; checks the profile and node limits */
export function mergeSandbox(
  base: SandboxReq | null,
  spec: SandboxSpec | undefined,
  profiles: ProfileLimits,
  file: string,
  line: number | null,
): SandboxReq | null {
  if (spec === undefined) return base
  if (spec === "none") return null
  const profile = spec.profile ?? base?.profile
  if (!profile) throw new ContentError(file, line, "sandbox needs a profile, for example { profile: linux }")
  const limits = profiles.get(profile)
  if (!limits) throw new ContentError(file, line, `unknown sandbox profile "${profile}". Known: ${[...profiles.keys()].join(", ") || "none"}`)
  // switching profile starts from that profile's defaults, not the other one's numbers
  const inherit = profile === base?.profile ? base : null
  const nodes = spec.nodes ?? inherit?.nodes ?? 1
  if (nodes > limits.nodes.max) throw new ContentError(file, line, `"${profile}" allows at most ${limits.nodes.max} nodes, not ${nodes}`)
  const memory = spec.memory ?? inherit?.memory
  const known = limits.addons?.map((a) => a.name) ?? []
  for (const a of spec.addons ?? [])
    if (!known.includes(a)) throw new ContentError(file, line, `"${profile}" has no add-on "${a}". Known: ${known.join(", ") || "none"}`)
  // add-ons add up down the levels while the profile stays the same
  const addons = [...new Set([...(inherit?.addons ?? []), ...(spec.addons ?? [])])].sort()
  const shell = spec.shell ?? inherit?.shell
  return {
    profile,
    nodes,
    ...(memory === undefined ? {} : { memory }),
    ...(addons.length ? { addons } : {}),
    ...(shell === undefined ? {} : { shell }),
  }
}

const nodes = (k: number) => `${k} node${k === 1 ? "" : "s"}`

/** a node number used by content must exist in the sandbox it runs in */
export function boundNode(what: string, n: number | undefined, sandbox: SandboxReq, scope: "lesson" | "module", file: string, line: number | null) {
  if (n !== undefined && n > sandbox.nodes)
    throw new ContentError(file, line, `${what} uses node ${n}, but this ${scope}'s sandbox has ${nodes(sandbox.nodes)}`)
}

/** a task or exercise and its checks */
export function boundItem(
  item: { kind: string; id: string; node?: number; checks: Check[] },
  sandbox: SandboxReq,
  scope: "lesson" | "module",
  file: string,
  line: number | null,
) {
  boundNode(`${item.kind} "${item.id}"`, item.node, sandbox, scope, file, line)
  for (const c of item.checks) boundNode(`check "${c.name}"`, c.node, sandbox, scope, file, line)
}
