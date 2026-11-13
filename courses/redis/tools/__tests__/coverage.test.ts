import { afterEach, beforeEach, describe, expect, it } from "bun:test"
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { check, commands, lint, pages } from "../coverage"

// a course of one module in a scratch dir, never the real one
const COVERAGE = `# What of Redis this course covers

## Commands

| Command | Group | Since | Lesson or exclusion |
| --- | --- | --- | --- |
| \`HEXPIRE\` | hash | 7.4.0 | \`hashes/field-expiry\` |
| \`HGET\` | hash | 2.0.0 | \`hashes/field-expiry\` |
| \`PFDEBUG\` | hyperloglog | 2.8.9 | out of scope: an internal command for testing |

## Docs pages

| Page | Lesson or exclusion |
| --- | --- |
| \`/develop/data-types/hashes/\` | \`hashes/field-expiry\` |
| \`/operate/rs/\` | out of scope: Redis Software, a paid product |

The end.
`

const DOCS = {
  HEXPIRE: { summary: "s", since: "7.4.0", group: "hash" },
  HGET: { summary: "s", since: "2.0.0", group: "hash" },
  PFDEBUG: { summary: "s", since: "2.8.9", group: "hyperloglog" },
  CONFIG: { summary: "s", since: "2.0.0", group: "server", subcommands: { "CONFIG|GET": { summary: "s", since: "2.0.0", group: "server" } } },
}

let root: string
const lessonFile = () => join(root, "modules", "hashes", "field-expiry.md")
function lesson(body: string) {
  writeFileSync(lessonFile(), `---\nid: field-expiry\nsources:\n  - https://redis.io/docs/latest/develop/data-types/hashes/\n---\n${body}\n`)
}
const task = (solution: string, check = "redis-cli ping") =>
  "```task\nid: t\ntitle: T\ngoal: g\nchecks:\n  - name: n\n    run: |\n" +
  check
    .split("\n")
    .map((l) => `      ${l}`)
    .join("\n") +
  "\n    expect: PONG\nsolution: |\n" +
  solution
    .split("\n")
    .map((l) => `  ${l}`)
    .join("\n") +
  "\n```"

beforeEach(() => {
  root = mkdtempSync(join(tmpdir(), "redis-coverage-"))
  mkdirSync(join(root, "modules", "hashes"), { recursive: true })
  writeFileSync(join(root, "coverage.md"), COVERAGE)
})
afterEach(() => rmSync(root, { recursive: true, force: true }))

describe("check", () => {
  it("names a command the owning lesson never mentions, and nothing once it does", () => {
    lesson("`HGET` reads a field.")
    expect(check(root, "hashes")).toEqual(["HEXPIRE (hashes/field-expiry)"])
    lesson("`HGET` reads a field and `HEXPIRE` sets its time to live.")
    expect(check(root, "hashes")).toEqual([])
  })
  it("names a page the owning lesson never cites", () => {
    writeFileSync(lessonFile(), "---\nid: field-expiry\n---\nHGET and HEXPIRE.\n")
    expect(check(root, "hashes")).toEqual(["/develop/data-types/hashes/ (hashes/field-expiry)"])
  })
  it("names every row of a lesson not written yet", () => {
    rmSync(join(root, "modules", "hashes"), { recursive: true })
    expect(check(root, "hashes")).toEqual(["HEXPIRE (hashes/field-expiry)", "HGET (hashes/field-expiry)", "/develop/data-types/hashes/ (hashes/field-expiry)"])
  })
})

describe("commands", () => {
  it("adds a row for a new command and refuses while it has no owner", () => {
    const f = join(root, "docs.json")
    writeFileSync(f, JSON.stringify({ ...DOCS, NEWCMD: { summary: "s", since: "8.10.0", group: "string" } }))
    expect(commands(root, f)).toEqual(["CONFIG", "CONFIG GET", "NEWCMD"])
    const md = readFileSync(join(root, "coverage.md"), "utf8")
    expect(md).toContain("| `NEWCMD` | string | 8.10.0 |  |")
    expect(md).toContain("| `HEXPIRE` | hash | 7.4.0 | `hashes/field-expiry` |")
    expect(md).toContain("The end.")
  })
  it("passes when every command has an owner or a reason", () => {
    const f = join(root, "docs.json")
    writeFileSync(f, JSON.stringify(DOCS))
    commands(root, f)
    const md = readFileSync(join(root, "coverage.md"), "utf8")
      .replace("| `CONFIG` | server | 2.0.0 |  |", "| `CONFIG` | server | 2.0.0 | out of scope: a container, taught through its subcommands |")
      .replace("| `CONFIG GET` | server | 2.0.0 |  |", "| `CONFIG GET` | server | 2.0.0 | `hashes/field-expiry` |")
    writeFileSync(join(root, "coverage.md"), md)
    expect(commands(root, f)).toEqual([])
  })
  it("reads the array form redis-cli prints without RESP3", () => {
    const f = join(root, "docs.json")
    writeFileSync(f, JSON.stringify(["HGET", ["summary", "s", "since", "2.0.0", "group", "hash"]]))
    expect(commands(root, f)).toEqual([])
  })
})

describe("pages", () => {
  it("refuses a page with no row", () => {
    const f = join(root, "pages.txt")
    writeFileSync(f, "/develop/data-types/hashes/\n/develop/data-types/arrays/\n")
    expect(pages(root, f)).toEqual(["/develop/data-types/arrays/"])
  })
})

describe("prefix rows", () => {
  it("covers every page under a prefix with one row, and needs the prefix in its lesson", () => {
    writeFileSync(join(root, "coverage.md"), COVERAGE.replace("| `/operate/rs/` |", "| `/develop/clients/go/*` | `hashes/field-expiry` |\n| `/operate/rs/*` |"))
    const f = join(root, "pages.txt")
    writeFileSync(f, "/develop/data-types/hashes/\n/operate/rs/clusters/\n/develop/clients/go/connect/\n")
    expect(pages(root, f)).toEqual([])
    expect(readFileSync(join(root, "coverage.md"), "utf8")).not.toContain("/operate/rs/clusters/")
    lesson("HGET and HEXPIRE.")
    expect(check(root, "hashes")).toEqual(["/develop/clients/go/* (hashes/field-expiry)"])
    lesson("HGET and HEXPIRE, and https://redis.io/docs/latest/develop/clients/go/ for Go.")
    expect(check(root, "hashes")).toEqual([])
  })
})

describe("lint", () => {
  it("refuses a typed command that never returns, and passes the bounded forms", () => {
    lesson(task("redis-cli SUBSCRIBE news"))
    expect(lint(root, "hashes")).toEqual(["field-expiry t: solution runs a command that never returns: redis-cli SUBSCRIBE news"])
    lesson(task("redis-cli --stat"))
    expect(lint(root, "hashes")).toHaveLength(1)
    lesson(task("redis-cli BLPOP jobs 0"))
    expect(lint(root, "hashes")).toHaveLength(1)
    lesson(task("timeout 2 redis-cli SUBSCRIBE news\nredis-cli --stat -i 1 | head -3\nredis-cli BLPOP jobs 1"))
    expect(lint(root, "hashes")).toEqual([])
  })
  it("refuses an editor, a pager, an export and a bare redis-cli prompt", () => {
    lesson(task("vim redis.conf\nexport X=1\nredis-cli\nless /var/log/redis/redis-server.log"))
    expect(lint(root, "hashes")).toHaveLength(4)
  })
  it("refuses MONITOR but not a config name that contains the word", () => {
    lesson(task("redis-cli MONITOR"))
    expect(lint(root, "hashes")).toHaveLength(1)
    lesson(task("redis-cli CONFIG SET latency-monitor-threshold 100"))
    expect(lint(root, "hashes")).toEqual([])
  })
  it("passes SENTINEL MONITOR, which returns", () => {
    lesson(task("redis-cli -p 26379 SENTINEL MONITOR mymaster node1 6379 2"))
    expect(lint(root, "hashes")).toEqual([])
    lesson(task("redis-cli -p 26379 MONITOR"))
    expect(lint(root, "hashes")).toHaveLength(1)
  })
  it("reads a heredoc body as file content, not as typed commands", () => {
    lesson(task("cat > cache.ts <<'EOF'\nexport const redis = createClient()\nless is more\nEOF\nnode cache.ts"))
    expect(lint(root, "hashes")).toEqual([])
    lesson(task("cat > cache.ts <<'EOF'\nexport const x = 1\nEOF\nexport X=1"))
    expect(lint(root, "hashes")).toEqual(["field-expiry t: solution exports a variable later modules would inherit: export X=1"])
  })
  it("refuses a fixed sleep in a check and passes one inside a polling loop", () => {
    lesson(task("redis-cli ping", "sleep 2\nredis-cli ping"))
    expect(lint(root, "hashes")).toEqual(["field-expiry t: a check sleeps a fixed time instead of polling"])
    lesson(task("redis-cli ping", "i=0; while [ $i -lt 50 ]; do redis-cli ping && break; i=$((i+1)); sleep 0.2; done"))
    expect(lint(root, "hashes")).toEqual([])
  })
})
