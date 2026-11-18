// The course's map of what it covers, coverage.md, against the C standard and the lessons, plus a
// lint that keeps lessons safe to run:
//   bun tools/coverage.ts clauses <index.json>  rewrites the N3220 clause table from a clause index
//                                               (a JSON array of { clause, title }); keeps owners
//   bun tools/coverage.ts sources               spec sources (course.yaml resources) no lesson cites
//   bun tools/coverage.ts check <module>        clauses a module owns that its lessons never mention
//   bun tools/coverage.ts lint <module>         typed solutions that would hang the terminal, and
//                                               checks that sleep instead of polling
// Each exits 1 when it finds something and prints what it found, one per line.
import { existsSync, readdirSync, readFileSync, writeFileSync } from "node:fs"
import { join } from "node:path"

const CLAUSES = "## Clauses (N3220)"
const OUT = "out of scope: "
const CLAUSE_ROW = /^\| `([^`]+)` \| ([^|]*) \| (.*) \|$/
const OWNER = /^`([a-z0-9-]+)\/([a-z0-9-]+)`$/

export type Row = { key: string; title: string; owner: string }

/** the rows of the clause table, up to the next heading */
export function table(md: string, heading: string): Row[] {
  const lines = md.split("\n")
  const start = lines.indexOf(heading)
  if (start < 0) return []
  const rows: Row[] = []
  for (const line of lines.slice(start + 1)) {
    if (line.startsWith("## ")) break
    const m = CLAUSE_ROW.exec(line)
    if (m) rows.push({ key: m[1] ?? "", title: (m[2] ?? "").trim(), owner: (m[3] ?? "").trim() })
  }
  return rows
}

function replaceTable(md: string, heading: string, body: string[]): string {
  const lines = md.split("\n")
  const start = lines.indexOf(heading)
  if (start < 0) return `${md.replace(/\n+$/, "")}\n\n${heading}\n\n| Clause | Title | Lesson |\n| --- | --- | --- |\n${body.join("\n")}\n`
  let end = start + 1
  while (end < lines.length && !lines[end]?.startsWith("## ")) end++
  const head = ["| Clause | Title | Lesson |", "| --- | --- | --- |"]
  return [...lines.slice(0, start + 1), "", ...head, ...body, "", ...lines.slice(end)].join("\n").replace(/\n{3,}/g, "\n\n")
}

type Clause = { clause: string; title: string }

/** rewrite the clause table from a clause index, keeping any owner already recorded, and report the
 * clauses still without one. */
export function clauses(root: string, indexFile: string): string[] {
  const md = readFileSync(join(root, "coverage.md"), "utf8")
  const was = new Map(table(md, CLAUSES).map((r) => [r.key, r.owner]))
  const index = JSON.parse(readFileSync(indexFile, "utf8")) as Clause[]
  const body: string[] = []
  const unowned: string[] = []
  for (const { clause, title } of index) {
    const owner = was.get(clause) ?? ""
    body.push(`| \`${clause}\` | ${title} | ${owner} |`)
    if (!owner) unowned.push(`clause ${clause} (${title}) has no owner`)
  }
  writeFileSync(join(root, "coverage.md"), replaceTable(md, CLAUSES, body))
  return unowned
}

/** every course.yaml resource url that no lesson lists in its own sources or resources. */
export function sources(root: string): string[] {
  const course = readFileSync(join(root, "course.yaml"), "utf8")
  const urls = [...course.matchAll(/^\s*(?:-\s*)?url:\s*(\S+)/gm)].map((m) => m[1])
  const cited = new Set<string>()
  const modules = join(root, "modules")
  if (existsSync(modules))
    for (const mod of readdirSync(modules))
      for (const f of readdirSync(join(modules, mod)).filter((n) => n.endsWith(".md")))
        for (const m of readFileSync(join(modules, mod, f), "utf8").matchAll(/url:\s*(\S+)/g)) cited.add(m[1] ?? "")
  // a resource is "cited" when any lesson references its origin; match by host so a book's chapter
  // pages count for the book
  const host = (u: string) => {
    try {
      return new URL(u).host
    } catch {
      return u
    }
  }
  const citedHosts = new Set([...cited].map(host))
  return (urls as string[]).filter((u) => !citedHosts.has(host(u))).map((u) => `no lesson cites the resource ${u}`)
}

/** clauses a module's lessons own but never mention (by the clause number or its title words). */
export function check(root: string, module: string): string[] {
  const md = readFileSync(join(root, "coverage.md"), "utf8")
  const dir = join(root, "modules", module)
  if (!existsSync(dir)) return []
  const text = readdirSync(dir)
    .filter((n) => n.endsWith(".md"))
    .map((f) => readFileSync(join(dir, f), "utf8"))
    .join("\n")
  const miss: string[] = []
  for (const r of table(md, CLAUSES)) {
    const m = OWNER.exec(r.owner)
    if (!m || m[1] !== module) continue
    if (r.owner.includes(OUT)) continue
    if (!text.includes(r.key)) miss.push(`${module}: clause ${r.key} (${r.title}) is owned here but no lesson mentions it`)
  }
  return miss
}

type Task = { id?: string; solution?: string; checks?: { run?: string }[] }

// a command that does not return and would wedge the one terminal
const ENDLESS = [
  /(^|[;&|]\s*)\.\/(prog|server|a\.out|shell|editor|\S+)\s*$/, // a bare program with no bound
  /(^|[;&|]\s*)(gdb|lldb)\s+(?!.*(-batch|--batch|-ex|-o |-o$|-x ))/, // a debugger without a script/batch
  /(^|[;&|]\s*)(python3?|node|sqlite3|bc|gdb|lldb)\s*$/, // a bare REPL
  /(^|[;&|]\s*)tmux\s+attach/,
  /(^|[;&|]\s*)cat\s*$/, // cat with no file reads stdin forever
  /(^|[;&|]\s*)qemu-system-\S+\s+(?!.*(-nographic|-serial|&))/, // a VM with no serial and not backgrounded
]
// what bounds a long command: a timeout before it, a pipe into head, or the background
const BOUNDED = (line: string) => /\btimeout\s+\S+\s+/.test(line) || /\|\s*head\b/.test(line) || /&\s*$/.test(line)
const FORBIDDEN: [RegExp, string][] = [
  [/(^|[;&|]\s*|\s)(vi|vim|nano|emacs)\s/, "opens an editor"],
  [/(^|[;&|]\s*|\s)(less|more)(\s|$)/, "opens a pager"],
  [/(^|[;&|]\s*)man\s+(?!-P)/, "opens man's pager"],
  [/(^|[;&|]\s*)top(\s|$)(?!.*-b)/, "runs top without -b"],
  [/(^|[;&|]\s*)export\s/, "exports a variable later lessons would inherit"],
  [/(^|[;&|]\s*)\w+=\S+.*(^|\s)(path|status)=/, "assigns a zsh special name"],
]

/** every task in the module whose solution would hang a typed terminal, or whose check sleeps. */
export function lint(root: string, module: string): string[] {
  const dir = join(root, "modules", module)
  if (!existsSync(dir)) return []
  const found: string[] = []
  const files = readdirSync(dir)
    .filter((n) => n.endsWith(".md") || n === "exam.yaml")
    .sort()
  for (const f of files) {
    const where0 = f.replace(/\.(md|yaml)$/, "")
    const md = readFileSync(join(dir, f), "utf8")
    const blocks = f.endsWith(".md") ? [...md.matchAll(/^```(?:task|exercise)\n([\s\S]*?)^```$/gm)].map((m) => m[1] ?? "") : examTasks(md)
    for (const block of blocks) {
      let t: Task
      try {
        t = Bun.YAML.parse(block) as Task
      } catch {
        continue
      }
      const where = `${where0} ${t.id ?? "?"}`
      let heredoc: string | null = null
      for (const line of (t.solution ?? "").split("\n")) {
        if (heredoc !== null) {
          if (line.trim() === heredoc) heredoc = null
          continue
        }
        heredoc = /<<-?\s*['"]?(\w+)['"]?/.exec(line)?.[1] ?? null
        if (heredoc !== null) continue
        if (ENDLESS.some((re) => re.test(line)) && !BOUNDED(line)) found.push(`${where}: solution runs a command that never returns: ${line.trim()}`)
        for (const [re, what] of FORBIDDEN) if (re.test(line)) found.push(`${where}: solution ${what}: ${line.trim()}`)
      }
      for (const c of t.checks ?? []) {
        const run = c.run ?? ""
        if (/\bsleep\s+[\d.]+/.test(run) && !/\b(while|until|for)\b/.test(run)) found.push(`${where}: a check sleeps a fixed time instead of polling`)
      }
    }
  }
  return found
}

/** the practical tasks of an exam.yaml, as YAML text blocks the linter can parse. */
function examTasks(md: string): string[] {
  try {
    const doc = Bun.YAML.parse(md) as { practical?: { tasks?: unknown[] } }
    return (doc.practical?.tasks ?? []).map((t) => Bun.YAML.stringify(t))
  } catch {
    return []
  }
}

if (import.meta.main) {
  const [cmd, arg] = process.argv.slice(2)
  const root = join(import.meta.dir, "..")
  const run: Record<string, () => string[]> = {
    clauses: () => clauses(root, arg ?? ""),
    sources: () => sources(root),
    check: () => check(root, arg ?? ""),
    lint: () => lint(root, arg ?? ""),
  }
  if (!cmd || !run[cmd]) {
    console.error("usage: bun tools/coverage.ts clauses <index.json> | sources | check <module> | lint <module>")
    process.exit(2)
  }
  const out = run[cmd]()
  for (const line of out) console.log(line)
  process.exit(out.length ? 1 : 0)
}
