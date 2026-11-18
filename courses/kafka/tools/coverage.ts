// The course's map of what it covers, coverage.md, against the Kafka 4.4 docs, its bin/ and the lessons:
//   bun tools/coverage.ts pages <pages.txt>  adds a row for each docs page in the list
//   bun tools/coverage.ts tools <tools.txt>  adds a row for each bin/ script in the list
//   bun tools/coverage.ts check <module>     the module's pages and scripts its lessons never mention
//   bun tools/coverage.ts lint <module>      consumers and wait loops with no bound, checks that sleep
//                                            instead of polling, and typed solutions that would hang
//                                            the terminal, with every @include expanded first
// Each exits 1 when it finds something and prints what it found, one per line.
import { existsSync, readdirSync, readFileSync, writeFileSync } from "node:fs"
import { dirname, join } from "node:path"

const PAGES = "## Docs pages"
const TOOLS = "## Tools"
const OUT = "out of scope: "
const ROW = /^\| `([^`]+)` \| (.*) \|$/
const OWNER = /^`([a-z0-9-]+)\/([a-z0-9-]+)`$/

type Row = { key: string; owner: string }

/** the rows of one table: the one under `heading`, up to the next heading */
function table(md: string, heading: string): Row[] {
  const lines = md.split("\n")
  const start = lines.indexOf(heading)
  if (start < 0) return []
  const rows: Row[] = []
  for (const line of lines.slice(start + 1)) {
    if (line.startsWith("## ")) break
    const m = ROW.exec(line)
    if (m?.[1] !== undefined) rows.push({ key: m[1], owner: (m[2] ?? "").trim() })
  }
  return rows
}

/** replaces the table under `heading` with `body`, or adds both at the end */
function replaceTable(md: string, heading: string, body: string[]): string {
  const lines = md.split("\n")
  const start = lines.indexOf(heading)
  if (start < 0) return `${md.trimEnd()}\n\n${heading}\n\n${body.join("\n")}\n`
  let end = start + 1
  while (end < lines.length && !(lines[end] ?? "").startsWith("## ")) end++
  // what follows the table under its heading (a closing sentence) stays
  const tail = lines.slice(start + 1, end).filter((l) => l !== "" && !l.startsWith("|"))
  const rest = [...body, ...(tail.length ? ["", ...tail] : [])]
  return [...lines.slice(0, start + 1), "", ...rest, "", ...lines.slice(end)].join("\n").replace(/\n{3,}/g, "\n\n")
}

const read = (root: string) => readFileSync(join(root, "coverage.md"), "utf8")

/** an owner cell that answers for its row: a lesson, or a reason it is left out */
const owned = (owner: string) => OWNER.test(owner) || owner.startsWith(OUT)

/** Adds a row under `heading` for each item in the list that has none, and returns the items
 *  with no owner. A row ending in * answers for every item under it, which needs no row. */
function listed(root: string, listFile: string, heading: string, header: string): string[] {
  const md = read(root)
  const known = new Map(table(md, heading).map((r) => [r.key, r.owner]))
  const prefixes = [...known.keys()].filter((k) => k.endsWith("*")).map((k) => k.slice(0, -1))
  const items = readFileSync(listFile, "utf8")
    .split("\n")
    .map((l) => l.trim())
    .filter(Boolean)
  for (const p of items) if (!known.has(p) && !prefixes.some((x) => p.startsWith(x))) known.set(p, "")
  const body = [header, "| --- | --- |"]
  for (const k of [...known.keys()].sort()) body.push(`| \`${k}\` | ${known.get(k)} |`)
  writeFileSync(join(root, "coverage.md"), replaceTable(md, heading, body))
  return [...known.entries()].filter(([, o]) => !owned(o)).map(([k]) => k)
}

/** every docs page in the list (`getting-started/quickstart`) has a row under "Docs pages" */
export const pages = (root: string, listFile: string) => listed(root, listFile, PAGES, "| Page | Lesson or exclusion |")

/** every bin/ script in the list (`kafka-topics.sh`) has a row under "Tools" */
export const tools = (root: string, listFile: string) => listed(root, listFile, TOOLS, "| Script | Lesson or exclusion |")

const escapeRe = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")

/** Every page and script coverage.md gives a lesson of `module` that the lesson never mentions,
 *  as `<item> (<module>/<lesson>)`. A lesson not written yet is missing all of its rows. A page
 *  counts when its path appears whole (security/security-model-connect is not
 *  security/security-model); a script when its name appears as a word. */
export function check(root: string, module: string): string[] {
  const md = read(root)
  const missing: string[] = []
  const text = (lesson: string) => {
    const f = join(root, "modules", module, `${lesson}.md`)
    return existsSync(f) ? readFileSync(f, "utf8") : ""
  }
  const mine = (r: Row) => {
    const m = OWNER.exec(r.owner)
    return m && m[1] === module ? (m[2] ?? null) : null
  }
  for (const r of table(md, PAGES)) {
    const l = mine(r)
    if (!l) continue
    const re = r.key.endsWith("*")
      ? new RegExp(`(^|[^A-Za-z0-9_-])${escapeRe(r.key.slice(0, -1))}`)
      : new RegExp(`(^|[^A-Za-z0-9_-])${escapeRe(r.key)}($|[^A-Za-z0-9_-])`)
    if (!re.test(text(l))) missing.push(`${r.key} (${module}/${l})`)
  }
  for (const r of table(md, TOOLS)) {
    const l = mine(r)
    if (!l) continue
    if (!new RegExp(`(^|[^A-Za-z0-9_.-])${escapeRe(r.key)}($|[^A-Za-z0-9_])`).test(text(l))) missing.push(`${r.key} (${module}/${l})`)
  }
  return missing
}

/* ---------- lint ---------- */

/** a line of a lesson or exam with its @include lines expanded, and where it came from */
type Line = { text: string; line: number; at: string }
/** a finding, with the line of the lesson or exam it is on, for sorting */
type Hit = { line: number; text: string }
/** text a shell runs, each of its lines with where it came from */
type Unit = { text: string; src: Line[] }
type Rules = { consumers?: boolean; loops?: boolean; sleeps?: boolean; typed?: boolean }

const INCLUDE = /^([ \t]*)@include[ \t]+(\S+)[ \t]*$/

/** The file's lines with every `@include` expanded as the compiler does it
 *  (packages/kit/src/compiler/includes.ts): relative to the including file, inside the module's
 *  folder, at the directive's indentation. An included line is placed at its directive's line, and
 *  says which file and line it came from. */
function expand(dir: string, file: string, hits: Hit[], top?: Line, chain: string[] = [], depth = 0): Line[] {
  let text = readFileSync(join(dir, file), "utf8")
  if (top) text = text.replace(/\n$/, "")
  const out: Line[] = []
  text.split("\n").forEach((raw, i) => {
    const here: Line = top
      ? { text: raw, line: top.line, at: `${top.at} (${[...chain, `${file}:${i + 1}`].join(", ")})` }
      : { text: raw, line: i + 1, at: `${file}:${i + 1}` }
    const m = INCLUDE.exec(raw)
    if (!m) {
      out.push(here)
      return
    }
    const [, indent = "", rel = ""] = m
    const target = join(dirname(file), rel)
    const bad =
      rel.startsWith("/") || rel.split("/").includes("..")
        ? "must be a relative path inside the lesson's folder"
        : depth > 4
          ? "is nested too deeply"
          : existsSync(join(dir, target))
            ? ""
            : "file not found"
    if (bad) {
      hits.push({ line: here.line, text: `${here.at}: @include ${rel} ${bad}` })
      out.push(here)
      return
    }
    for (const l of expand(dir, target, hits, top ?? here, top ? [...chain, `${file}:${i + 1}`] : [], depth + 1))
      out.push({ ...l, text: l.text ? indent + l.text : l.text })
  })
  return out
}

/** The script as a shell reads it, offsets unchanged: `code` with comments and line continuations
 *  blanked, `typed` with heredoc bodies blanked as well (file content, not commands), and `region`,
 *  which says for each character whether it is in the script (0) or in its n-th heredoc body. */
function prep(text: string): { code: string; typed: string; region: number[] } {
  const code = text.split("")
  const typed = text.split("")
  const region: number[] = new Array(text.length).fill(0)
  const blank = (a: string[], i: number) => {
    if (a[i] !== "\n") a[i] = " "
  }
  const wordStart = (i: number, start: number) => i === start || /[\s;&|(]/.test(text[i - 1] ?? "")
  let quote = ""
  let body: string | null = null
  let bodies = 0
  const waiting: string[] = []
  let start = 0
  for (const line of text.split("\n")) {
    const end = start + line.length
    if (body !== null) {
      // a heredoc body: its quotes do not carry over to its next line
      let q = ""
      for (let i = start; i < end; i++) {
        blank(typed, i)
        region[i] = bodies
        const ch = text[i]
        if (q) {
          if (ch === q) q = ""
        } else if (ch === "\\") i++
        else if (ch === "'" || ch === '"') q = ch
        else if (ch === "#" && wordStart(i, start)) {
          for (let k = i; k < end; k++) {
            blank(code, k)
            blank(typed, k)
            region[k] = bodies
          }
          break
        }
      }
      if (line.trim() === body) {
        body = waiting.shift() ?? null
        if (body !== null) bodies++
      } else region[end] = bodies
    } else {
      for (let i = start; i < end; i++) {
        const ch = text[i]
        if (quote === "'") {
          if (ch === "'") quote = ""
          continue
        }
        if (ch === "\\") {
          // a line continuation: the next line is the same command
          if (i + 1 === end && end < text.length) for (const a of [code, typed]) a[i] = a[end] = " "
          i++
          continue
        }
        if (quote === '"') {
          if (ch === '"') quote = ""
          continue
        }
        if (ch === "'" || ch === '"') {
          quote = ch
          continue
        }
        if (ch === "#" && wordStart(i, start)) {
          for (let k = i; k < end; k++) {
            blank(code, k)
            blank(typed, k)
          }
          break
        }
        const h = text[i - 1] === "<" ? null : /^<<-?[ \t]*(['"]?)([A-Za-z_]\w*)\1/.exec(text.slice(i, end))
        if (h?.[2]) {
          waiting.push(h[2])
          i += h[0].length - 1
        }
      }
      if (quote === "" && waiting.length) {
        body = waiting.shift() ?? null
        bodies++
      }
    }
    start = end + 1
  }
  return { code: code.join(""), typed: typed.join(""), region }
}

/** shell words, quotes removed */
function words(s: string): string[] {
  const out: string[] = []
  let cur = ""
  let q = ""
  for (const ch of s) {
    if (q) {
      if (ch === q) q = ""
      else cur += ch
    } else if (ch === "'" || ch === '"') q = ch
    else if (/\s/.test(ch)) {
      if (cur) out.push(cur)
      cur = ""
    } else cur += ch
  }
  if (cur) out.push(cur)
  return out
}

// words that may stand before a command without making it an argument
const LEAD = new Set(["setsid", "nohup", "exec", "env", "time", "command", "stdbuf", "nice", "ionice", "!", "if", "then", "do", "else", "elif", "while", "until"])

/** whether the words before a command are only variable settings and commands that run the next
 *  word as a command (timeout, sudo, sh -c and the like) */
function onlyLead(t: string[]): boolean {
  for (let k = 0; k < t.length; ) {
    const w = t[k] ?? ""
    if (/^[A-Za-z_]\w*=/.test(w)) k++
    else if (LEAD.has(w)) {
      k++
      while ((t[k] ?? "").startsWith("-")) k++
    } else if (w === "timeout") {
      k++
      while ((t[k] ?? "").startsWith("-")) k += /^-[sk]$/.test(t[k] ?? "") ? 2 : 1
      k++
    } else if (w === "sudo") {
      k++
      while ((t[k] ?? "").startsWith("-")) k += /^-[ugCDhpRrTU]$/.test(t[k] ?? "") ? 2 : 1
    } else if (w === "su") {
      while (k < t.length && t[k] !== "-c") k++
      k++
    } else if (/^(sh|bash|dash|zsh)$/.test(w) && t[k + 1] === "-c") k += 2
    else return false
  }
  return true
}

/** the arguments of the command whose name ends at `from`: up to the end of the simple command,
 *  or the closing quote of the string it is in (an inner shell's -c) */
function argsAfter(code: string, from: number): string {
  let q = ""
  let depth = 0
  let j = from
  for (; j < code.length; j++) {
    const ch = code[j] ?? ""
    const prev = code[j - 1] ?? " "
    if (q) {
      if (ch === q) q = ""
    } else if (ch === "(") depth++
    else if (ch === ")") {
      if (depth === 0) break
      depth--
    } else if (ch === "&" && (/[<>]/.test(prev) || code[j + 1] === ">")) continue
    else if (depth === 0 && /[\n;&|`]/.test(ch)) break
    else if (ch === "'" || ch === '"') {
      if (depth > 0 || /[\s=(]/.test(prev)) q = ch
      else break
    }
  }
  return code.slice(from, j)
}

/** For a name at `i` (of length `len`): whether it is run as a command, not passed as an argument
 *  (`pkill -f kafka-console-consumer.sh`), whether a pipe feeds its stdin, and its arguments. */
function command(code: string, i: number, len: number): { run: boolean; fed: boolean; args: string } {
  let w = i
  while (w > 0 && !/[\s;&|()<>`'"]/.test(code[w - 1] ?? "")) w--
  const path = code.slice(w, i)
  const next = code[i + len] ?? ""
  if ((path && !path.endsWith("/")) || path.includes("=") || (next && !/[\s;&|)`'"<>]/.test(next))) return { run: false, fed: false, args: "" }
  let s = w
  while (s > 0 && !/[\n;&|(`{]/.test(code[s - 1] ?? "")) s--
  const fed = code[s - 1] === "|" && code[s - 2] !== "|"
  return { run: onlyLead(words(code.slice(s, w))), fed, args: argsAfter(code, i + len) }
}

/** the arguments that are not options, option values or redirections */
function positional(args: string): string[] {
  const t = words(args)
  const out: string[] = []
  for (let k = 0; k < t.length; k++) {
    const w = t[k] ?? ""
    if (/^\d*(>>?|<<?|&>)$/.test(w)) k++
    else if (/^\d*(>|<|&>)/.test(w)) continue
    else if (w.startsWith("-")) {
      if (!w.includes("=")) k++
    } else out.push(w)
  }
  return out
}

/** whether a word at `at` starts a command: at the start of a line, after a separator or a keyword,
 *  or first in an inner shell's -c string */
function commandAt(code: string, at: number): boolean {
  if (at > 0 && /[\w$./-]/.test(code[at - 1] ?? "")) return false
  let j = at - 1
  while (j >= 0 && (code[j] === " " || code[j] === "\t")) j--
  if (j < 0 || code[j] === "\n") return true
  const c = code[j] ?? ""
  if (";&|({`!".includes(c)) return true
  if (c === "'" || c === '"') return /-c\s*$/.test(code.slice(Math.max(0, j - 8), j))
  return /(^|[\s;&|(])(do|then|else|elif|time)$/.test(code.slice(Math.max(0, j - 6), j + 1))
}

/** Where the loop whose keyword is at `at` ends, after its `done`, or null when it is not a shell
 *  loop (no `do` in the same script or heredoc body: Python's `while True:`). */
function loopEnd(code: string, region: number[], at: number): number | null {
  const re = /(while|until|for|select|do|done)(?=[\s;&|)`'"]|$)/g
  re.lastIndex = at
  let depth = 0
  let sawDo = false
  for (let m = re.exec(code); m; m = re.exec(code)) {
    if (region[m.index] !== region[at] || !commandAt(code, m.index)) continue
    if (m[1] === "do") sawDo ||= depth === 1
    else if (m[1] === "done") {
      if (--depth === 0) return sawDo ? m.index + 4 : null
    } else depth++
  }
  return sawDo ? code.length : null
}

/** every loop of these kinds in the script, as [start, end) */
function loops(code: string, region: number[], kinds: RegExp): [number, number][] {
  const out: [number, number][] = []
  for (const m of code.matchAll(kinds)) {
    if (!commandAt(code, m.index)) continue
    const end = loopEnd(code, region, m.index)
    if (end !== null) out.push([m.index, end])
  }
  return out
}

// a counter test in a loop: [ $n -ge 60 ], test "$i" -lt 50, (( n < 60 ))
const COUNTER = /(\[|\btest)\s[^\]\n;]*\s-(ge|gt|lt|le)\s|\(\([^)]*[<>]/
// timeout N in front of an inner shell whose -c string the loop is in
const TIMEOUT = /\btimeout\s+(?:-\S+\s+(?:[A-Z]+\s+)?)*[\d.]+[smhd]?\s+[^\n]*?-c\s*(['"])/g

function underTimeout(code: string, at: number): boolean {
  const before = code.slice(0, at)
  for (const m of before.matchAll(TIMEOUT)) if (!before.slice(m.index + m[0].length).includes(m[1] ?? "'")) return true
  return false
}

const CONSUMER = /kafka-console-(?:share-)?consumer\.sh/g
const HELP = /(^|\s)(--help|-h|--version|-V)(\s|$)/
// where a typed command starts, for the rules below
const AT = String.raw`(?:^\s*|[;&|(]\s*|\$\(\s*|\bsudo\s+(?:-\S+\s+)*)`
const FORBIDDEN: [RegExp, string][] = [
  [new RegExp(`${AT}(vi|vim|nvim|nano|emacs|sudoedit|visudo)(\\s|$)`), "opens an editor"],
  [new RegExp(`${AT}crontab\\s+-e\\b`), "opens an editor"],
  [new RegExp(`${AT}(less|more|most)(\\s|$)`), "opens a pager"],
  [/(^\s*|[;&|]\s*)man\s+(?!-P)/, "opens man's pager"],
  [/(^\s*|[;&|]\s*)top(\s|$)(?!.*-b)/, "runs top without -b"],
  [/(^\s*|[;&|(]\s*)export\s/, "exports a variable later modules would inherit"],
]
// commands that wait for typed input unless something feeds their stdin
const PROMPTS: [RegExp, (args: string) => boolean][] = [
  [/kafka-console-producer\.sh/g, () => true],
  [/\bkcat\b/g, (a) => /(^|\s)-P(\s|$)/.test(a)],
  [/kafka-metadata-shell\.sh/g, (a) => positional(a).length === 0],
  [/\bpsql\b/g, (a) => !/(^|\s)(-c|--command|-f|--file|-l|--list)(\s|=|$)/.test(a)],
  [/\b(node|python3?|jshell|bash|sh)\b/g, (a) => positional(a).length === 0 && !/(^|\s)-\S/.test(a)],
]

/** the rules, over one script, as hits at their lines */
function lintUnit(u: Unit, where: string, rules: Rules, hits: Hit[]) {
  const { code, typed, region } = prep(u.text)
  const physical = u.text.split("\n")
  const hit = (at: number, what: string) => {
    let n = 0
    for (let i = 0; i < at; i++) if (u.text[i] === "\n") n++
    const src = u.src[Math.min(n, u.src.length - 1)]
    if (src) hits.push({ line: src.line, text: `${src.at}: ${where}: ${what}: ${(physical[n] ?? "").trim()}` })
  }
  if (rules.consumers)
    for (const m of code.matchAll(CONSUMER)) {
      const c = command(code, m.index, m[0].length)
      if (c.run && !HELP.test(c.args) && !/--timeout-ms\b/.test(c.args)) hit(m.index, "a console consumer with no --timeout-ms")
    }
  if (rules.loops)
    for (const [a, b] of loops(code, region, /(while|until)(?=\s)/g)) {
      if (/^\s+(IFS=("[^"]*"|'[^']*'|\S*)\s+)?(read|getopts)\b/.test(code.slice(a + 5))) continue
      if (!COUNTER.test(code.slice(a, b)) && !underTimeout(code, a)) hit(a, "a wait loop with no bound")
    }
  if (rules.sleeps) {
    const masked = code.split("")
    for (const [a, b] of loops(code, region, /(while|until|for|select)(?=\s)/g)) for (let i = a; i < b; i++) if (masked[i] !== "\n") masked[i] = " "
    for (const m of masked.join("").matchAll(/(^|[\s;&|(`])sleep\s+[\d.$]/g)) hit(m.index + (m[1] ?? "").length, "a check sleeps a fixed time instead of polling")
  }
  if (rules.typed) {
    let off = 0
    for (const line of typed.split("\n")) {
      if (line.trim()) for (const [re, what] of FORBIDDEN) if (re.test(line)) hit(off + line.search(/\S/), what)
      off += line.length + 1
    }
    for (const [re, waits] of PROMPTS)
      for (const m of typed.matchAll(re)) {
        const c = command(typed, m.index, m[0].length)
        if (c.run && !c.fed && !c.args.includes("<") && !HELP.test(c.args) && waits(c.args)) hit(m.index, "waits at a prompt")
      }
  }
}

/** a YAML field's value, its lines placed at the lines of the block it came from */
function field(lines: Line[], k: number, value: string): Unit {
  const after = (lines[k]?.text ?? "").replace(/^\s*(-\s+)?[\w-]+:/, "").trim()
  const inline = after !== "" && !/^[|>]/.test(after)
  const src = value.split("\n").map((_, i) => (inline ? lines[k] : lines[k + 1 + i]) ?? lines[k]) as Line[]
  return { text: value, src }
}

type Task = { id?: string; setup?: unknown; solution?: unknown; checks?: { run?: unknown }[] }

/** a task's setup, checks and solution, its keys at `indent` in lines [from, to) */
function lintTask(lines: Line[], from: number, to: number, indent: number, t: Task, where: string, hits: Hit[]) {
  const key = (k: string) => {
    for (let i = from; i < to; i++) if ((lines[i]?.text ?? "").startsWith(`${" ".repeat(indent)}${k}:`)) return i
    return -1
  }
  const at = key("setup")
  if (typeof t.setup === "string" && at >= 0) lintUnit(field(lines, at, t.setup), `${where} setup`, { consumers: true, loops: true }, hits)
  let r = key("checks")
  if (Array.isArray(t.checks) && r >= 0)
    t.checks.forEach((c, n) => {
      do r++
      while (r < to && !/^\s*(-\s+)?run:(\s|$)/.test(lines[r]?.text ?? ""))
      if (r < to && typeof c?.run === "string") lintUnit(field(lines, r, c.run), `${where} check ${n + 1}`, { consumers: true, loops: true, sleeps: true }, hits)
    })
  const s = key("solution")
  if (typeof t.solution === "string" && s >= 0) lintUnit(field(lines, s, t.solution), `${where} solution`, { consumers: true, loops: true, typed: true }, hits)
}

const PROMPT = /^(\$|PS [A-Za-z]:[^>]*>)(?: (.*))?$/

/** a lesson's console sessions, sh blocks and tasks */
function lintLesson(lines: Line[], hits: Hit[]) {
  for (let i = 0; i < lines.length; i++) {
    const m = /^(\s*)(`{3,})(\S*)/.exec(lines[i]?.text ?? "")
    if (!m) continue
    const [, indent = "", ticks = "", lang = ""] = m
    const close = new RegExp(`^\\s*${ticks}\`*\\s*$`)
    let j = i + 1
    while (j < lines.length && !close.test(lines[j]?.text ?? "")) j++
    const body = lines.slice(i + 1, j)
    if (lang === "console")
      for (let k = 0; k < body.length; k++) {
        const raw = body[k]?.text ?? ""
        const p = PROMPT.exec(raw.startsWith(indent) ? raw.slice(indent.length) : raw)
        if (!p) continue
        const src = [body[k] as Line]
        let text = p[2] ?? ""
        while (text.endsWith("\\") && k + 1 < body.length && !PROMPT.test(body[k + 1]?.text ?? "")) {
          k++
          text += `\n${body[k]?.text ?? ""}`
          src.push(body[k] as Line)
        }
        lintUnit({ text, src }, "console", { consumers: true, loops: true }, hits)
      }
    else if (["sh", "bash", "shell"].includes(lang)) lintUnit({ text: body.map((l) => l.text).join("\n"), src: body }, "sh", { consumers: true, loops: true }, hits)
    else if (lang === "task") {
      let t: Task
      try {
        t = (Bun.YAML.parse(body.map((l) => l.text).join("\n")) ?? {}) as Task
      } catch (e) {
        hits.push({ line: lines[i]?.line ?? 0, text: `${lines[i]?.at}: task: does not parse: ${(e as Error).message}` })
        continue
      }
      const first = body.find((l) => l.text.trim())?.text ?? ""
      lintTask(body, 0, body.length, first.length - first.trimStart().length, t, `task ${t.id ?? "?"}`, hits)
    }
    i = j
  }
}

/** an exam's practical: its own setup, and each task's setup, checks and solution */
function lintExam(lines: Line[], hits: Hit[]) {
  let o: { practical?: { setup?: unknown; tasks?: Task[] } }
  try {
    o = (Bun.YAML.parse(lines.map((l) => l.text).join("\n")) ?? {}) as typeof o
  } catch (e) {
    hits.push({ line: 1, text: `exam.yaml: does not parse: ${(e as Error).message}` })
    return
  }
  const p = o.practical
  const pi = lines.findIndex((l) => /^practical:\s*$/.test(l.text))
  if (!p || pi < 0) return
  if (typeof p.setup === "string") {
    const k = lines.findIndex((l, i) => i > pi && l.text.startsWith("  setup:"))
    if (k >= 0) lintUnit(field(lines, k, p.setup), "exam setup", { consumers: true, loops: true }, hits)
  }
  const tasks = Array.isArray(p.tasks) ? p.tasks : []
  let from = pi
  const starts = tasks.map((t) => {
    const re = new RegExp(`^(\\s*)-\\s+id:\\s*['"]?${escapeRe(String(t.id ?? ""))}['"]?\\s*$`)
    while (from < lines.length && !re.test(lines[from]?.text ?? "")) from++
    return from
  })
  tasks.forEach((t, n) => {
    const at = starts[n] ?? lines.length
    if (at >= lines.length) return
    const indent = (/^(\s*)-/.exec(lines[at]?.text ?? "")?.[1] ?? "").length + 2
    lintTask(lines, at, starts[n + 1] ?? lines.length, indent, t, `exam ${t.id ?? "?"}`, hits)
  })
}

/** Every console consumer with no --timeout-ms and every wait loop with no bound, in a lesson's
 *  console and sh blocks or a task's or the exam's setup, checks and solution; every check that
 *  sleeps instead of polling; and every typed solution that would hang the terminal (an editor, a
 *  pager, an export, a prompt). One line per finding: `<file>:<line>: <where>: <what>: <the line>`,
 *  an included file's own line in brackets. */
export function lint(root: string, module: string): string[] {
  const dir = join(root, "modules", module)
  if (!existsSync(dir)) return []
  const files = readdirSync(dir)
    .filter((n) => n.endsWith(".md"))
    .sort()
  if (existsSync(join(dir, "exam.yaml"))) files.push("exam.yaml")
  const out: string[] = []
  for (const f of files) {
    const hits: Hit[] = []
    const lines = expand(dir, f, hits)
    if (f === "exam.yaml") lintExam(lines, hits)
    else lintLesson(lines, hits)
    out.push(...hits.sort((a, b) => a.line - b.line).map((h) => h.text))
  }
  return out
}

if (import.meta.main) {
  const [cmd, arg] = process.argv.slice(2)
  const root = join(import.meta.dir, "..")
  const run: Record<string, (a: string) => string[]> = {
    pages: (a) => pages(root, a),
    tools: (a) => tools(root, a),
    check: (a) => check(root, a),
    lint: (a) => lint(root, a),
  }
  const f = cmd ? run[cmd] : undefined
  if (!f || !arg) {
    console.error("usage: bun tools/coverage.ts pages <pages.txt> | tools <tools.txt> | check <module> | lint <module>")
    process.exit(2)
  }
  const out = f(arg)
  for (const l of out) console.log(l)
  process.exit(out.length ? 1 : 0)
}
