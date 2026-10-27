// The course's map of what it covers, coverage.md, against the lessons and the image:
//   bun tools/coverage.ts check <module>        the module's LPIC items its lessons never mention
//   bun tools/coverage.ts commands <inventory>  rewrites the command table from an inventory.sh list
// Each exits 1 when it finds something; `commands` then leaves coverage.md as it was.
import { existsSync, readFileSync, writeFileSync } from "node:fs"
import { join } from "node:path"

const HEADER = "| Package | Commands | Module or exclusion |"
const OUT = "out of scope: "
// the rows of programs neither the base image nor an add-on built so far installs: kept, so the
// module each goes to is there when the add-on that brings it is built
const PENDING = "## Commands no node has yet"
const PENDING_INTRO = [
  "Programs the course teaches or leaves out that no node has yet: the base image does not install",
  "them, and the add-on that does is not built yet. Each row moves to the table above when",
  "`bun tools/coverage.ts commands` finds its program in a node's inventory.",
]
// the same programs as coreutils' under a gnu prefix: counted, never given rows
const GNU = "gnu-coreutils"

const LPIC_ROW = /^\| (\d{3}\.\d+) [^|]*\| `(.*)` \| `([a-z0-9-]+)` \| `([a-z0-9-]+)` \|$/
const COMMAND_ROW = /^\| `([^`]+)` \| (.+?) \| (.+) \|$/

// an item is in a lesson when each part of it is: `menu.lst, grub.cfg and grub.conf` is three parts,
// and a part counts by its first word, so `EFI System Partition (ESP)` needs `efi`. A `*` matches
// what a lesson puts in its place (`/etc/*-release`), and a one-character part (`i, o, a`) is in
// every lesson, so it is not looked for
function parts(item: string): RegExp[] {
  return item
    .replace(/\([^)]*\)/g, " ")
    .split(/,|\s+(?:and|or)\s+/)
    .map((p) => (p.trim().split(/\s+/)[0] ?? "").replace(/[/.]+$/, ""))
    .filter((w) => w.length > 1)
    .map((w) => new RegExp(w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&").replace(/\\\*/g, "\\S*"), "i"))
}

/** Every LPIC item coverage.md gives a lesson of `module` that the lesson's Markdown never mentions,
 *  as `<objective>: <item>`. A lesson not written yet is missing all of its items. */
export function check(root: string, module: string): string[] {
  const missing: string[] = []
  const text = new Map<string, string>()
  for (const line of readFileSync(join(root, "coverage.md"), "utf8").split("\n")) {
    const m = LPIC_ROW.exec(line)
    if (!m || m[3] !== module) continue
    const [, objective, item, , lesson] = m as unknown as [string, string, string, string, string]
    if (!text.has(lesson)) {
      const file = join(root, "modules", module, `${lesson}.md`)
      text.set(lesson, existsSync(file) ? readFileSync(file, "utf8") : "")
    }
    const md = text.get(lesson) ?? ""
    if (!parts(item).every((re) => re.test(md))) missing.push(`${objective}: ${item}`)
  }
  return missing
}

function byCodePoint(a: string, b: string): number {
  return a < b ? -1 : a > b ? 1 : 0
}

/** a package's rows: program lists by the module or exclusion they go to, in the order first met */
type Table = Map<string, Map<string, string[]>>

function add(t: Table, pkg: string, dest: string, prog: string) {
  const dests = t.get(pkg) ?? new Map<string, string[]>()
  t.set(pkg, dests)
  dests.set(dest, [...(dests.get(dest) ?? []), prog])
}

function render(t: Table): string[] {
  const rows = [HEADER, "| --- | --- | --- |"]
  for (const pkg of [...t.keys()].sort(byCodePoint)) {
    for (const [dest, progs] of t.get(pkg) ?? []) rows.push(`| \`${pkg}\` | ${progs.map((p) => `\`${p}\``).join(" ")} | ${dest} |`)
  }
  return rows
}

/** the rows of the table whose header is the first at or after `from`, as [header, end) */
function tableAt(lines: string[], from: number): [number, number] | null {
  const start = lines.indexOf(HEADER, from)
  if (start < 0) return null
  let end = start + 2
  while (end < lines.length && lines[end]?.startsWith("|")) end++
  return [start, end]
}

/** Rewrites coverage.md's command table from an inventory of `package: program...` lines. Each
 *  program keeps the module or exclusion its row gives it, under the package the inventory names.
 *  A program the table has and the inventory does not keeps its row under PENDING, the commands
 *  no node has yet, and comes back when an inventory has it. A program with no row, two rows that
 *  disagree, or a module course.yaml does not have is a problem, and with any problem the file is
 *  left as it was. */
export function commands(root: string, inventory: string): { problems: string[]; summary: string } {
  const file = join(root, "coverage.md")
  const lines = readFileSync(file, "utf8").split("\n")
  const pendingAt = lines.indexOf(PENDING)
  const main = tableAt(lines, 0)
  if (!main || (pendingAt >= 0 && main[0] > pendingAt)) return { problems: [`no command table in ${file}`], summary: "" }
  const pending = pendingAt >= 0 ? tableAt(lines, pendingAt) : null

  const course = Bun.YAML.parse(readFileSync(join(root, "course.yaml"), "utf8")) as {
    modules?: { id: string }[]
  }
  const modules = new Set((course.modules ?? []).map((m) => m.id))

  const problems: string[] = []
  const owner = new Map<string, { pkg: string; dest: string }>()
  const rows = [main, pending].flatMap((t) => (t ? lines.slice(t[0] + 2, t[1]) : []))
  for (const line of rows) {
    const m = COMMAND_ROW.exec(line)
    if (!m) {
      problems.push(`not a row: ${line}`)
      continue
    }
    const [, pkg, progs, dest] = m as unknown as [string, string, string, string]
    for (const [, prog] of progs.matchAll(/`([^`]+)`/g) as IterableIterator<[string, string]>) {
      const had = owner.get(prog)
      if (had !== undefined && had.dest !== dest) {
        problems.push(`two rows: ${prog} (${had.dest}, ${dest})`)
        continue
      }
      owner.set(prog, { pkg, dest })
      const id = /^`([a-z0-9-]+)`$/.exec(dest)?.[1]
      if (id !== undefined && !modules.has(id)) problems.push(`no such module: ${id} (${prog})`)
      else if (id === undefined && !dest.startsWith(OUT)) problems.push(`neither a module nor ${OUT.trim()} ${dest} (${prog})`)
    }
  }

  let gnu = 0
  let total = 0
  let excluded = 0
  const seen = new Set<string>()
  const table: Table = new Map()
  for (const line of readFileSync(inventory, "utf8").split("\n")) {
    if (!line.trim()) continue
    const colon = line.indexOf(": ")
    const pkg = line.slice(0, colon)
    const progs = line
      .slice(colon + 2)
      .split(/\s+/)
      .filter(Boolean)
      .sort(byCodePoint)
    if (pkg === GNU) {
      gnu += progs.length
      continue
    }
    for (const prog of progs) {
      const dest = owner.get(prog)?.dest
      if (dest === undefined) {
        problems.push(`no row: ${pkg}: ${prog}`)
        continue
      }
      seen.add(prog)
      add(table, pkg, dest, prog)
      total++
      if (dest.startsWith(OUT)) excluded++
    }
  }
  if (problems.length) return { problems, summary: "" }

  const waiting: Table = new Map()
  for (const prog of [...owner.keys()].sort(byCodePoint)) {
    const o = owner.get(prog)
    if (o && !seen.has(prog)) add(waiting, o.pkg, o.dest, prog)
  }
  let out = lines
  // the old section of the commands no node has yet goes, with the blank line before it
  if (pendingAt >= 0) out = [...lines.slice(0, lines[pendingAt - 1] === "" ? pendingAt - 1 : pendingAt), ...lines.slice(pending ? pending[1] : pendingAt + 1)]
  out = [...out.slice(0, main[0]), ...render(table), ...out.slice(main[1])]
  if (waiting.size) {
    while (out.at(-1) === "") out.pop()
    out.push("", PENDING, "", ...PENDING_INTRO, "", ...render(waiting), "")
  }
  writeFileSync(file, out.join("\n"))
  const left = [...waiting.values()].flatMap((d) => [...d.values()]).flat().length
  return {
    problems,
    summary: `commands ${total} (+${gnu} gnu* names), mapped ${total - excluded}, excluded ${excluded}${left ? `; ${left} no node has yet` : ""}`,
  }
}

if (import.meta.main) {
  const root = join(import.meta.dir, "..")
  const [what, arg] = process.argv.slice(2)
  if (what === "check" && arg) {
    const missing = check(root, arg)
    for (const m of missing) console.log(m)
    process.exit(missing.length ? 1 : 0)
  }
  if (what === "commands" && arg) {
    const { problems, summary } = commands(root, arg)
    for (const p of problems) console.log(p)
    if (problems.length) process.exit(1)
    console.error(summary)
    process.exit(0)
  }
  console.error("usage: bun tools/coverage.ts check <module> | commands <inventory.txt>")
  process.exit(2)
}
