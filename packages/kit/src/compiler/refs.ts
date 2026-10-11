import { BLOCK_LANGS, ITEM_LANGS } from "./blocks"
import { ContentError } from "./errors"

const REF = /\[\[([a-z0-9][a-z0-9-]*)\]\]/g
const FENCE = /^\s*(`{3,}|~{3,})\s*([^\s`]*)/
/** keys of kit items, exams and outlines whose values are commands, files or patterns, not prose */
const CODE_KEY = /^(\s*)(- )?(run|expect|match|setup|before|solution|starter|accept|pattern|not):(.*)$/
const SPAN = /(`+).+?\1/g

/** a fence that is open: its character and length, and whether its body is code, prose or a YAML item */
type Fence = { char: string; len: number; kind: "code" | "prose" | "yaml" }

function opens(line: string): Fence | null {
  const m = FENCE.exec(line)
  if (!m) return null
  const kind = ITEM_LANGS.has(m[2]) ? "yaml" : BLOCK_LANGS.has(m[2]) ? "prose" : "code"
  return { char: m[1][0], len: m[1].length, kind }
}

function closes(line: string, f: Fence): boolean {
  const m = FENCE.exec(line)
  return !!m && m[1][0] === f.char && m[1].length >= f.len && line.trim() === m[1]
}

/** applies `f` to the parts of a line outside inline code spans */
function outsideCode(line: string, f: (text: string) => string): string {
  let out = ""
  let last = 0
  for (const m of line.matchAll(SPAN)) {
    out += f(line.slice(last, m.index)) + m[0]
    last = m.index + m[0].length
  }
  return out + f(line.slice(last))
}

/**
 * Expands `[[module-id]]` to "Module N", N being the module's place in the outline, so that
 * references stay right when modules are added or moved. An id that names no module is an
 * error, reported with its line, unless `lenient`, when it becomes "Module ?".
 *
 * `self` is the id of the module the file belongs to, and a reference to it is an error: it
 * expands to the number of the module the reader is already in, so "([[engine-administration]]'s
 * systemd lesson)" renders as "(Module 21's systemd lesson)" inside Module 21. Say "this module's
 * systemd lesson" instead, which needs no reference at all.
 *
 * References are expanded in prose only. Rust (`[[0]]`) and Cargo's TOML (`[[bin]]`,
 * `[[package]]`) use double brackets, so code fences other than kit blocks, inline code, and the
 * code fields of kit items, exams and outlines (`run`, `setup`, `solution` …) are left as they are.
 */
export function expandModuleRefs(src: string, file: string, numbers: ReadonlyMap<string, number>, lenient = false, self?: string): string {
  if (!src.includes("[[")) return src
  const expand = (text: string, line: number) =>
    text.replace(REF, (_, id: string) => {
      if (id === self && !lenient) {
        throw new ContentError(file, line, `[[${id}]] is the module this file is already in; write "this module's …" instead`)
      }
      const n = numbers.get(id)
      if (n !== undefined) return `Module ${n}`
      if (lenient) return "Module ?"
      throw new ContentError(file, line, `[[${id}]] names no module in course.yaml`)
    })
  const base = /\.ya?ml$/.test(file) ? "yaml" : "prose"
  const stack: Fence[] = []
  // in YAML, the column of a code key whose value goes on in the more indented lines below it
  let codeAt: number | null = null
  return src
    .split("\n")
    .map((line, i) => {
      const top = stack.at(-1)
      const kind = top?.kind ?? base
      if (kind === "yaml" && codeAt !== null) {
        if (!line.trim() || line.length - line.trimStart().length > codeAt) return line
        codeAt = null
      }
      if (top && closes(line, top)) {
        stack.pop()
        return line
      }
      if (kind === "code") return line
      const f = opens(line)
      if (f) {
        stack.push(f)
        return line
      }
      if (kind === "yaml") {
        const k = CODE_KEY.exec(line)
        if (k) {
          const value = k[4].trim()
          if (!value || value.startsWith("|") || value.startsWith(">")) codeAt = k[1].length + (k[2] ? 2 : 0)
          return line
        }
      }
      return outsideCode(line, (text) => expand(text, i + 1))
    })
    .join("\n")
}
