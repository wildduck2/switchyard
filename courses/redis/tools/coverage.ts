// The course's map of what it covers, coverage.md, against the server and the lessons:
//   bun tools/coverage.ts commands <docs.json>  rewrites the command table from the server's
//                                               `redis-cli -3 --json COMMAND DOCS`
//   bun tools/coverage.ts pages <pages.txt>     adds a row for each docs page in the list
//   bun tools/coverage.ts check <module>        the module's commands and pages its lessons never
//                                               mention
//   bun tools/coverage.ts lint <module>         typed solutions that would hang the terminal, and
//                                               checks that sleep instead of polling
// Each exits 1 when it finds something and prints what it found, one per line.
import { existsSync, readdirSync, readFileSync, writeFileSync } from "node:fs"
import { join } from "node:path"

const COMMANDS = "## Commands"
const PAGES = "## Docs pages"
const OUT = "out of scope: "
const COMMAND_ROW = /^\| `([^`]+)` \| ([^|]*) \| ([^|]*) \| (.*) \|$/
const PAGE_ROW = /^\| `([^`]+)` \| (.*) \|$/
const OWNER = /^`([a-z0-9-]+)\/([a-z0-9-]+)`$/

type Row = { key: string; cells: string[]; owner: string }

/** the rows of one table: the one under `heading`, up to the next heading */
function table(md: string, heading: string, row: RegExp): Row[] {
  const lines = md.split("\n")
  const start = lines.indexOf(heading)
  if (start < 0) return []
  const rows: Row[] = []
  for (const line of lines.slice(start + 1)) {
    if (line.startsWith("## ")) break
    const m = row.exec(line)
    if (!m || m[1] === undefined) continue
    const cells = m.slice(1).map((c) => (c ?? "").trim())
    rows.push({ key: m[1], cells, owner: cells[cells.length - 1] ?? "" })
  }
  return rows
}

/** replaces the table under `heading` with `body`, or adds both before the end */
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

/** RESP2's flat [k, v, k, v] pairs, or RESP3's map, as an object */
function obj(x: unknown): Record<string, unknown> {
  if (Array.isArray(x)) {
    const o: Record<string, unknown> = {}
    for (let i = 0; i + 1 < x.length; i += 2) o[String(x[i])] = x[i + 1]
    return o
  }
  return (x ?? {}) as Record<string, unknown>
}

type Cmd = { name: string; group: string; since: string }

/** every command and subcommand in a COMMAND DOCS dump, `CONFIG|GET` written `CONFIG GET` */
export function docsCommands(json: unknown): Cmd[] {
  const out: Cmd[] = []
  const walk = (all: unknown) => {
    for (const [name, d] of Object.entries(obj(all))) {
      const doc = obj(d)
      out.push({ name: name.toUpperCase().replace("|", " "), group: String(doc.group ?? ""), since: String(doc.since ?? "") })
      if (doc.subcommands) walk(doc.subcommands)
    }
  }
  walk(json)
  return out.sort((a, b) => a.name.localeCompare(b.name))
}

/** Rewrites the command table from a COMMAND DOCS dump, keeping every owner already given, and
 *  returns the commands that have none. */
export function commands(root: string, docsFile: string): string[] {
  const md = read(root)
  const known = new Map(table(md, COMMANDS, COMMAND_ROW).map((r) => [r.key, r.owner]))
  const cmds = docsCommands(JSON.parse(readFileSync(docsFile, "utf8")))
  const body = ["| Command | Group | Since | Lesson or exclusion |", "| --- | --- | --- | --- |"]
  const missing: string[] = []
  for (const c of cmds) {
    const owner = known.get(c.name) ?? ""
    if (!owned(owner)) missing.push(c.name)
    body.push(`| \`${c.name}\` | ${c.group} | ${c.since} | ${owner} |`)
  }
  writeFileSync(join(root, "coverage.md"), replaceTable(md, COMMANDS, body))
  return missing
}

/** Adds a row for each page in the list that has none, and returns the pages with no owner. */
export function pages(root: string, listFile: string): string[] {
  const md = read(root)
  const rows = table(md, PAGES, PAGE_ROW)
  const known = new Map(rows.map((r) => [r.key, r.owner]))
  // a row ending in * answers for every page under it, which then needs no row of its own
  const prefixes = [...known.keys()].filter((k) => k.endsWith("*")).map((k) => k.slice(0, -1))
  const list = readFileSync(listFile, "utf8")
    .split("\n")
    .map((l) => l.trim())
    .filter(Boolean)
  for (const p of list) if (!known.has(p) && !prefixes.some((x) => p.startsWith(x))) known.set(p, "")
  const body = ["| Page | Lesson or exclusion |", "| --- | --- |"]
  for (const p of [...known.keys()].sort()) body.push(`| \`${p}\` | ${known.get(p)} |`)
  writeFileSync(join(root, "coverage.md"), replaceTable(md, PAGES, body))
  return [...known.entries()].filter(([, o]) => !owned(o)).map(([p]) => p)
}

const escapeRe = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")

/** Every command and page coverage.md gives a lesson of `module` that the lesson never mentions,
 *  as `<item> (<module>/<lesson>)`. A lesson not written yet is missing all of its rows. A
 *  command counts when its name appears as a word, in any case; a page when its path does. */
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
  for (const r of table(md, COMMANDS, COMMAND_ROW)) {
    const l = mine(r)
    if (!l) continue
    const re = new RegExp(`(^|[^A-Za-z0-9_.])${escapeRe(r.key).replace(/ /g, "\\s+")}($|[^A-Za-z0-9_])`, "i")
    if (!re.test(text(l))) missing.push(`${r.key} (${module}/${l})`)
  }
  for (const r of table(md, PAGES, PAGE_ROW)) {
    const l = mine(r)
    if (!l) continue
    if (!text(l).includes(r.key.replace(/\*$/, ""))) missing.push(`${r.key} (${module}/${l})`)
  }
  return missing
}

// commands that wait for ever unless something bounds them
const ENDLESS = [
  /\bredis-cli\b.*\b(P|S)?SUBSCRIBE\b/i,
  // SENTINEL MONITOR adds a primary and returns
  /\bredis-cli\b(?!.*\bSENTINEL\s+MONITOR\b).*\sMONITOR(\s|$)/i,
  /\bredis-cli\b.*--(stat|latency|latency-history|latency-dist)\b/,
  /\bredis-cli\b.*--ldb\b/,
  /\bredis-cli\b.*\b(BLPOP|BRPOP|BLMOVE|BLMPOP|BRPOPLPUSH|BZPOPMIN|BZPOPMAX|BZMPOP)\b.*\s0(\s|$)/i,
  /\bredis-cli\b.*\bBLOCK\s+0\b/i,
]
// what bounds one: a timeout before it, a head after it, or the background
const BOUNDED = (line: string) => /\btimeout\s+\S+\s+/.test(line) || /\|\s*head\b/.test(line) || /&\s*$/.test(line)
const FORBIDDEN: [RegExp, string][] = [
  [/(^|[;&|]\s*|\s)(vi|vim|nano|emacs)\s/, "opens an editor"],
  [/(^|[;&|]\s*|\s)(less|more)(\s|$)/, "opens a pager"],
  [/(^|[;&|]\s*)man\s+(?!-P)/, "opens man's pager"],
  [/(^|[;&|]\s*)top(\s|$)(?!.*-b)/, "runs top without -b"],
  [/(^|[;&|]\s*)export\s/, "exports a variable later modules would inherit"],
  [/^\s*redis-cli(\s+-[hpn]\s+\S+|\s+-3|\s+-c)*\s*$/, "opens redis-cli's prompt and waits at it"],
]

type Task = { id?: string; solution?: string; checks?: { run?: string }[] }

/** Every task in the module whose solution would hang a typed terminal, or whose check sleeps a
 *  fixed time rather than polling, as `<lesson> <task>: <what>`. */
export function lint(root: string, module: string): string[] {
  const dir = join(root, "modules", module)
  if (!existsSync(dir)) return []
  const found: string[] = []
  for (const f of readdirSync(dir)
    .filter((n) => n.endsWith(".md"))
    .sort()) {
    const lesson = f.replace(/\.md$/, "")
    const md = readFileSync(join(dir, f), "utf8")
    for (const m of md.matchAll(/^```task\n([\s\S]*?)^```$/gm)) {
      const t = Bun.YAML.parse(m[1] ?? "") as Task
      const where = `${lesson} ${t.id ?? "?"}`
      let heredoc: string | null = null
      for (const line of (t.solution ?? "").split("\n")) {
        // a heredoc body is file content, not a typed command: skip it up to its terminator
        if (heredoc !== null) {
          if (line.trim() === heredoc) heredoc = null
          continue
        }
        heredoc = /<<-?\s*['"]?(\w+)['"]?/.exec(line)?.[1] ?? null
        if (ENDLESS.some((re) => re.test(line)) && !BOUNDED(line)) found.push(`${where}: solution runs a command that never returns: ${line.trim()}`)
        for (const [re, what] of FORBIDDEN) if (re.test(line)) found.push(`${where}: solution ${what}: ${line.trim()}`)
      }
      for (const c of t.checks ?? []) {
        const run = c.run ?? ""
        if (/\bsleep\s+\d/.test(run) && !/\b(while|until)\b/.test(run)) found.push(`${where}: a check sleeps a fixed time instead of polling`)
      }
    }
  }
  return found
}

if (import.meta.main) {
  const [cmd, arg] = process.argv.slice(2)
  const root = join(import.meta.dir, "..")
  const run: Record<string, (a: string) => string[]> = {
    commands: (a) => commands(root, a),
    pages: (a) => pages(root, a),
    check: (a) => check(root, a),
    lint: (a) => lint(root, a),
  }
  const f = cmd ? run[cmd] : undefined
  if (!f || !arg) {
    console.error("usage: bun tools/coverage.ts commands <docs.json> | pages <pages.txt> | check <module> | lint <module>")
    process.exit(2)
  }
  const out = f(arg)
  for (const l of out) console.log(l)
  process.exit(out.length ? 1 : 0)
}
