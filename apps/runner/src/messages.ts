/**
 * Validation for messages from the browser. Every field is checked for type and range,
 * and the result is a fresh object, so unknown keys never reach the sandbox.
 */
import { MAX_NODES } from "@switchyard/kit/profile"
import { type ClientMsg, EDITOR_TERM, MAX_EXEC_MS, nodeOfTerm, type SandboxReq } from "@switchyard/kit/protocol"

type Raw = Record<string, unknown>

const int = (v: unknown, min: number, max: number): v is number => typeof v === "number" && Number.isInteger(v) && v >= min && v <= max
const id = (v: unknown): v is number => int(v, 0, Number.MAX_SAFE_INTEGER)
const node = (v: unknown): v is number => int(v, 1, MAX_NODES)
const size = (v: unknown): v is number => int(v, 1, 1000)
const text = (v: unknown): v is string => typeof v === "string"
const term = (v: unknown): v is string => text(v) && nodeOfTerm(v) !== null
/** an absolute path in a node */
const folder = (v: unknown): v is string => text(v) && v.startsWith("/") && v.length <= 4096 && !v.includes("\0")

/** an optional field: absent is fine, present must pass */
const opt = <T>(v: unknown, ok: (x: unknown) => x is T): v is T | undefined => v === undefined || ok(v)

function sandboxReq(v: unknown): SandboxReq | null {
  if (!v || typeof v !== "object" || Array.isArray(v)) return null
  const r = v as Raw
  if (!text(r.profile) || !/^[a-z][a-z0-9-]*$/.test(r.profile) || !node(r.nodes) || !opt(r.memory, (x): x is number => int(x, 128, 65_536))) return null
  return r.memory === undefined ? { profile: r.profile, nodes: r.nodes } : { profile: r.profile, nodes: r.nodes, memory: r.memory }
}

/** drop undefined optional fields so results compare cleanly */
const clean = <T extends object>(o: T): T => Object.fromEntries(Object.entries(o).filter(([, v]) => v !== undefined)) as T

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
    case "term.start":
      // a node's shell on its node, or the editor on node 1; only the editor opens in a folder
      if (!term(m.term) || !node(m.node) || nodeOfTerm(m.term) !== m.node || !size(m.cols) || !size(m.rows)) return null
      if (m.folder !== undefined && (m.term !== EDITOR_TERM || !folder(m.folder))) return null
      return clean({ t: "term.start" as const, term: m.term, node: m.node, cols: m.cols, rows: m.rows, folder: m.folder as string | undefined })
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
    default:
      return null
  }
}
