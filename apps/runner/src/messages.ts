/**
 * Validation for messages from the browser. Every field is checked for type and range,
 * and the result is a fresh object, so unknown keys never reach the sandbox.
 */
import { ADDON_NAME } from "@switchyard/kit/addon"
import { MAX_NODES } from "@switchyard/kit/profile"
import { type ClientMsg, MAX_EXEC_MS, nodeOfTerm, type SandboxReq, shellOfTerm } from "@switchyard/kit/protocol"

type Raw = Record<string, unknown>

const int = (v: unknown, min: number, max: number): v is number => typeof v === "number" && Number.isInteger(v) && v >= min && v <= max
const id = (v: unknown): v is number => int(v, 0, Number.MAX_SAFE_INTEGER)
const node = (v: unknown): v is number => int(v, 1, MAX_NODES)
const size = (v: unknown): v is number => int(v, 1, 1000)
const text = (v: unknown): v is string => typeof v === "string"
const term = (v: unknown): v is string => text(v) && nodeOfTerm(v) !== null

/** an optional field: absent is fine, present must pass */
const opt = <T>(v: unknown, ok: (x: unknown) => x is T): v is T | undefined => v === undefined || ok(v)
/** add-on names, as many as a profile could have */
const names = (v: unknown): v is string[] => Array.isArray(v) && v.length <= 32 && v.every((x) => text(x) && ADDON_NAME.test(x))
const profileName = (v: unknown): v is string => text(v) && /^[a-z][a-z0-9-]*$/.test(v)

/** drop undefined optional fields so results compare cleanly */
const clean = <T extends object>(o: T): T => Object.fromEntries(Object.entries(o).filter(([, v]) => v !== undefined)) as T

function sandboxReq(v: unknown): SandboxReq | null {
  if (!v || typeof v !== "object" || Array.isArray(v)) return null
  const r = v as Raw
  if (!profileName(r.profile) || !node(r.nodes) || !opt(r.memory, (x): x is number => int(x, 128, 65_536)) || !opt(r.addons, names)) return null
  return clean({ profile: r.profile, nodes: r.nodes, memory: r.memory, addons: r.addons })
}

export function parseClientMsg(raw: string | Buffer): ClientMsg | null {
  let m: Raw
  try {
    const v = JSON.parse(String(raw)) as unknown
    if (!v || typeof v !== "object" || Array.isArray(v)) return null
    m = v as Raw
  } catch {
    return null
  }
  switch (m.t) {
    case "hello":
      return text(m.token) && int(m.protocol, 0, 1000) ? { t: "hello", token: m.token, protocol: m.protocol } : null
    case "sandbox.ensure": {
      const req = sandboxReq(m.req)
      if (!id(m.id) || !req || !opt(m.replace, (x): x is boolean => typeof x === "boolean")) return null
      return clean({ t: "sandbox.ensure" as const, id: m.id, req, replace: m.replace })
    }
    case "term.start": {
      // a node's shell, on its own node, as the profile's user: the profile's shell, or the one its term is named for
      if (!term(m.term) || !node(m.node) || nodeOfTerm(m.term) !== m.node || !size(m.cols) || !size(m.rows)) return null
      const shell = shellOfTerm(m.term)
      if ((m.shell ?? null) !== shell) return null
      return clean({ t: "term.start" as const, term: m.term, node: m.node, cols: m.cols, rows: m.rows, shell: shell ?? undefined })
    }
    case "term.input":
      return term(m.term) && text(m.data) ? { t: "term.input", term: m.term, data: m.data } : null
    case "term.resize":
      return term(m.term) && size(m.cols) && size(m.rows) ? { t: "term.resize", term: m.term, cols: m.cols, rows: m.rows } : null
    case "term.close":
      return term(m.term) ? { t: "term.close", term: m.term } : null
    case "exec":
      if (!id(m.id) || !text(m.cmd) || !opt(m.node, node) || !opt(m.timeoutMs, (x): x is number => int(x, 1, MAX_EXEC_MS))) return null
      return clean({ t: "exec" as const, id: m.id, cmd: m.cmd, node: m.node, timeoutMs: m.timeoutMs })
    case "write":
      if (
        !id(m.id) ||
        !text(m.path) ||
        !m.path.startsWith("/") ||
        !text(m.content) ||
        !opt(m.mode, (x): x is number => int(x, 0, 0o7777)) ||
        !opt(m.node, node)
      )
        return null
      return clean({ t: "write" as const, id: m.id, path: m.path, content: m.content, mode: m.mode, node: m.node })
    case "reset":
      return id(m.id) && (m.mode === "soft" || m.mode === "hard") ? { t: "reset", id: m.id, mode: m.mode } : null
    case "addons":
      return id(m.id) && profileName(m.profile) && names(m.addons) ? { t: "addons", id: m.id, profile: m.profile, addons: m.addons } : null
    default:
      return null
  }
}
