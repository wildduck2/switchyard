import { afterEach, beforeEach, describe, expect, it } from "bun:test"
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { check, lint, pages, tools } from "../coverage"

// a course of one module in a scratch dir, never the real one
const COVERAGE = `# What of Kafka this course covers

Every page and every script goes to a lesson.

## Docs pages

| Page | Lesson or exclusion |
| --- | --- |
| \`getting-started/quickstart\` | \`basics/reading\` |
| \`operations\` | out of scope: the section's index, a list of its pages |
| \`security/security-model\` | \`basics/reading\` |

## Tools

| Script | Lesson or exclusion |
| --- | --- |
| \`kafka-console-consumer.sh\` | \`basics/reading\` |
| \`kafka-replica-verification.sh\` | out of scope: deprecated |
| \`kafka-topics.sh\` | \`basics/writing\` |

## Comparison products

| Product | Lessons that compare it |
| --- | --- |
| RabbitMQ | \`basics/reading\` |

The end.
`

let root: string
const mod = () => join(root, "modules", "basics")
const md = () => readFileSync(join(root, "coverage.md"), "utf8")
const list = (name: string, body: string) => {
  const f = join(root, name)
  writeFileSync(f, body)
  return f
}
// the body starts on line 4, after three lines of frontmatter
function lesson(body: string, name = "reading") {
  writeFileSync(join(mod(), `${name}.md`), `---\nid: ${name}\n---\n${body}\n`)
}
const block = (s: string, indent: string) =>
  s
    .split("\n")
    .map((l) => (l ? indent + l : l))
    .join("\n")
type T = { setup?: string; solution?: string; checks?: string[] }
const fields = (t: T, i: string) =>
  [
    `${i}title: T`,
    `${i}goal: g`,
    ...(t.setup ? [`${i}setup: |`, block(t.setup, `${i}  `)] : []),
    `${i}checks:`,
    ...(t.checks ?? ["kafka-topics.sh --bootstrap-server localhost:9092 --list"]).flatMap((c, n) => [
      `${i}  - name: c${n}`,
      `${i}    run: |`,
      block(c, `${i}      `),
      `${i}    expect: x`,
    ]),
    ...(t.solution ? [`${i}solution: |`, block(t.solution, `${i}  `)] : []),
  ].join("\n")
const task = (t: T) => `\`\`\`task\nid: t\n${fields(t, "")}\n\`\`\``
function exam(t: T, setup?: string) {
  const practical = ["practical:", ...(setup ? ["  setup: |", block(setup, "    ")] : []), "  tasks:", "    - id: p", fields(t, "      ")]
  writeFileSync(join(mod(), "exam.yaml"), ["id: basics-exam", "title: Exam", "questions: []", ...practical].join("\n") + "\n")
}

beforeEach(() => {
  root = mkdtempSync(join(tmpdir(), "kafka-coverage-"))
  mkdirSync(join(mod(), "shared"), { recursive: true })
  writeFileSync(join(root, "coverage.md"), COVERAGE)
})
afterEach(() => rmSync(root, { recursive: true, force: true }))

describe("pages", () => {
  it("adds a row for a page with none, refuses it, and keeps the other tables", () => {
    expect(pages(root, list("pages.txt", "getting-started/quickstart\nimplementation/log\noperations\n"))).toEqual(["implementation/log"])
    expect(md()).toContain("| `implementation/log` |  |")
    expect(md()).toContain("| `kafka-topics.sh` | `basics/writing` |")
    expect(md()).toContain("| RabbitMQ | `basics/reading` |")
    expect(md()).toContain("The end.")
  })
  it("passes when every page has an owner or a reason", () => {
    expect(pages(root, list("pages.txt", "getting-started/quickstart\noperations\nsecurity/security-model\n"))).toEqual([])
  })
  it("covers every page under a prefix row with that one row", () => {
    writeFileSync(join(root, "coverage.md"), COVERAGE.replace("| `operations` |", "| `streams/*` | out of scope: x |\n| `operations` |"))
    expect(pages(root, list("pages.txt", "operations\nstreams/developer-guide/testing\n"))).toEqual([])
    expect(md()).not.toContain("streams/developer-guide/testing")
  })
})

describe("tools", () => {
  it("adds a row for a script with none and refuses it", () => {
    expect(tools(root, list("tools.txt", "kafka-topics.sh\nkafka-storage.sh\n"))).toEqual(["kafka-storage.sh"])
    expect(md()).toContain("| `kafka-storage.sh` |  |")
    expect(md()).toContain("| `getting-started/quickstart` | `basics/reading` |")
  })
  it("passes when every script has an owner or a reason", () => {
    expect(tools(root, list("tools.txt", "kafka-console-consumer.sh\nkafka-replica-verification.sh\nkafka-topics.sh\n"))).toEqual([])
  })
  it("makes the table when coverage.md has none", () => {
    writeFileSync(join(root, "coverage.md"), "# Coverage\n")
    expect(tools(root, list("tools.txt", "kafka-topics.sh\n"))).toEqual(["kafka-topics.sh"])
    expect(md()).toContain("## Tools\n\n| Script | Lesson or exclusion |\n| --- | --- |\n| `kafka-topics.sh` |  |")
  })
})

describe("check", () => {
  it("names the pages and scripts a module's lessons never mention", () => {
    lesson("Read [the quickstart](https://kafka.apache.org/44/getting-started/quickstart/) and run `kafka-console-consumer.sh`.")
    expect(check(root, "basics")).toEqual(["security/security-model (basics/reading)", "kafka-topics.sh (basics/writing)"])
    lesson("See https://kafka.apache.org/44/security/security-model/ for the rest.", "reading")
    lesson("`kafka-topics.sh --list`", "writing")
    expect(check(root, "basics")).toEqual(["getting-started/quickstart (basics/reading)", "kafka-console-consumer.sh (basics/reading)"])
  })
  it("does not count a longer page path or a longer script name", () => {
    lesson("getting-started/quickstart, kafka-console-consumer.sh and https://kafka.apache.org/44/security/security-model-connect/")
    lesson("`run-kafka-topics.sh`", "writing")
    expect(check(root, "basics")).toEqual(["security/security-model (basics/reading)", "kafka-topics.sh (basics/writing)"])
  })
  it("names every row of a lesson not written yet, and nothing of other modules", () => {
    expect(check(root, "basics")).toEqual([
      "getting-started/quickstart (basics/reading)",
      "security/security-model (basics/reading)",
      "kafka-console-consumer.sh (basics/reading)",
      "kafka-topics.sh (basics/writing)",
    ])
    expect(check(root, "other")).toEqual([])
  })
})

describe("lint: consumers", () => {
  it("refuses a console consumer with no --timeout-ms in a console block, at its line", () => {
    lesson("```console runnable\n$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic t --from-beginning\nhello\n```")
    expect(lint(root, "basics")).toEqual([
      "reading.md:5: console: a console consumer with no --timeout-ms: kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic t --from-beginning",
    ])
  })
  it("passes --timeout-ms on a continuation line, and refuses --max-messages alone", () => {
    lesson("```console runnable\n$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic t \\\n    --timeout-ms 5000\nhello\n```")
    expect(lint(root, "basics")).toEqual([])
    lesson("```console runnable\n$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic t --max-messages 5\n```")
    expect(lint(root, "basics")).toHaveLength(1)
  })
  it("refuses a share consumer in an sh block", () => {
    lesson("```sh runnable\nmkdir -p ~/lab\nkafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic t --group g > ~/lab/out.txt\n```")
    expect(lint(root, "basics")).toEqual([
      "reading.md:6: sh: a console consumer with no --timeout-ms: kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic t --group g > ~/lab/out.txt",
    ])
  })
  it("refuses one in a task's setup, check and solution", () => {
    lesson(
      task({
        setup: "kafka-console-consumer.sh --topic a > /tmp/x 2>&1 &",
        checks: ["kafka-console-consumer.sh --topic a --max-messages 1"],
        solution: "$kbin/kafka-console-consumer.sh --topic a --max-messages 1 > out.txt",
      }),
    )
    const found = lint(root, "basics")
    expect(found).toHaveLength(3)
    expect(found[0]).toStartWith("reading.md:9: task t setup: a console consumer with no --timeout-ms: ")
    expect(found[1]).toStartWith("reading.md:13: task t check 1: a console consumer with no --timeout-ms: ")
    expect(found[2]).toStartWith("reading.md:16: task t solution: a console consumer with no --timeout-ms: ")
  })
  it("refuses one in an exam task and in the practical's setup", () => {
    exam({ solution: "kafka-console-consumer.sh --topic a --max-messages 1" }, "kafka-console-consumer.sh --topic b &")
    const found = lint(root, "basics")
    expect(found).toEqual([
      "exam.yaml:6: exam setup: a console consumer with no --timeout-ms: kafka-console-consumer.sh --topic b &",
      "exam.yaml:17: exam p solution: a console consumer with no --timeout-ms: kafka-console-consumer.sh --topic a --max-messages 1",
    ])
  })
  it("passes the name as an argument, in a comment, with --help, and inside a bounded su -c", () => {
    lesson(
      "```sh\npkill -f kafka-console-consumer.sh || true\n# kafka-console-consumer.sh reads a topic\nkafka-console-consumer.sh --help\nls /opt/kafka/bin/kafka-console-consumer.sh\n" +
        'su learner -c "cd && kafka-console-consumer.sh --topic a --timeout-ms 3000 > out.txt"\n```',
    )
    expect(lint(root, "basics")).toEqual([])
    lesson('```sh\nsu learner -c "cd && kafka-console-consumer.sh --topic a > out.txt"\n```')
    expect(lint(root, "basics")).toHaveLength(1)
  })
  it("expands @include first, and names the included file and its line", () => {
    writeFileSync(join(mod(), "shared", "wait.sh"), "# helpers\nread_all() {\n  kafka-console-consumer.sh --topic \"$1\" --from-beginning\n}\n")
    lesson(task({ setup: "@include shared/wait.sh\nread_all t" }))
    expect(lint(root, "basics")).toEqual([
      'reading.md:9 (shared/wait.sh:3): task t setup: a console consumer with no --timeout-ms: kafka-console-consumer.sh --topic "$1" --from-beginning',
    ])
  })
})

describe("lint: wait loops", () => {
  it("refuses an until loop with no bound", () => {
    lesson(task({ setup: "until kafka-topics.sh --list | grep -q t; do sleep 1; done" }))
    expect(lint(root, "basics")).toEqual(["reading.md:9: task t setup: a wait loop with no bound: until kafka-topics.sh --list | grep -q t; do sleep 1; done"])
  })
  it("passes a loop bounded by a counter", () => {
    lesson(task({ setup: "w=0; until kafka-topics.sh --list | grep -q t || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done" }))
    expect(lint(root, "basics")).toEqual([])
    lesson(task({ setup: 'n=0\nwhile pgrep -f x >/dev/null; do\n  n=$((n+1)); [ "$n" -ge 30 ] && break\n  sleep 1\ndone' }))
    expect(lint(root, "basics")).toEqual([])
  })
  it("passes a loop under timeout N, on its line or in a -c string that spans lines", () => {
    lesson(task({ setup: "timeout 60 sh -c 'until grep -q started log; do sleep 1; done'\ntimeout 60 sh -c '\n  until grep -q ready log; do sleep 1; done\n'" }))
    expect(lint(root, "basics")).toEqual([])
  })
  it("passes a loop that reads its input", () => {
    lesson(
      "```sh\nkcat -C -t t -e | while read -r line; do echo \"$line\"; done\n" +
        "cut -f1,2 x | while IFS=\"$(printf '\\t')\" read -r k v; do echo \"$k\"; done\n```",
    )
    expect(lint(root, "basics")).toEqual([])
  })
  it("refuses an unbounded loop inside a bounded one, and one typed at a console prompt", () => {
    lesson(task({ setup: "for f in a b; do until test -e $f; do sleep 1; done; done" }))
    expect(lint(root, "basics")).toEqual(["reading.md:9: task t setup: a wait loop with no bound: for f in a b; do until test -e $f; do sleep 1; done; done"])
    lesson("```console runnable\n$ while pgrep -f 'kafka\\.Kafka' >/dev/null; do sleep 1; done; echo stopped\nstopped\n```")
    expect(lint(root, "basics")).toHaveLength(1)
  })
  it("does not read a loop in other languages as a shell loop", () => {
    lesson("```sh\ncat > a.py <<'EOF'\nwhile True:\n    print(\"done\")\nEOF\ncat > A.java <<'EOF'\ndo { i++; } while (i < n);\nEOF\n```")
    expect(lint(root, "basics")).toEqual([])
  })
})

describe("lint: checks that sleep", () => {
  it("refuses a fixed sleep in a check and passes one inside a polling loop", () => {
    lesson(task({ checks: ["sleep 2\nkafka-topics.sh --bootstrap-server localhost:9092 --list"] }))
    expect(lint(root, "basics")).toEqual(["reading.md:11: task t check 1: a check sleeps a fixed time instead of polling: sleep 2"])
    lesson(task({ checks: ["i=0; while [ $i -lt 50 ]; do kafka-topics.sh --list | grep -q t && break; i=$((i+1)); sleep 0.2; done"] }))
    expect(lint(root, "basics")).toEqual([])
  })
  it("leaves a sleep in a setup alone", () => {
    lesson(task({ setup: "sleep 2" }))
    expect(lint(root, "basics")).toEqual([])
  })
})

describe("lint: typed solutions", () => {
  it("refuses an editor, a pager, man, top and an export", () => {
    lesson(task({ solution: "vim server.properties\nexport X=1\nkafka-topics.sh --describe | less\nman kafka\ntop" }))
    const found = lint(root, "basics")
    expect(found).toEqual([
      "reading.md:14: task t solution: opens an editor: vim server.properties",
      "reading.md:15: task t solution: exports a variable later modules would inherit: export X=1",
      "reading.md:16: task t solution: opens a pager: kafka-topics.sh --describe | less",
      "reading.md:17: task t solution: opens man's pager: man kafka",
      "reading.md:18: task t solution: runs top without -b: top",
    ])
  })
  it("refuses a producer that waits for typed lines, and passes one fed by a pipe, a file or a heredoc", () => {
    lesson(task({ solution: "kafka-console-producer.sh --bootstrap-server localhost:9092 --topic t" }))
    expect(lint(root, "basics")).toEqual([
      "reading.md:14: task t solution: waits at a prompt: kafka-console-producer.sh --bootstrap-server localhost:9092 --topic t",
    ])
    lesson(
      task({
        solution:
          "seq 3 | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic t\n" +
          "kafka-console-producer.sh --bootstrap-server localhost:9092 --topic t < in.txt\n" +
          "kafka-console-producer.sh --bootstrap-server localhost:9092 --topic t <<'EOF'\na\nEOF",
      }),
    )
    expect(lint(root, "basics")).toEqual([])
  })
  it("refuses the metadata shell, kcat -P and psql at their prompts", () => {
    lesson(task({ solution: "kafka-metadata-shell.sh --snapshot s.log\nkcat -b localhost:9092 -P -t t\npsql -d shop" }))
    expect(lint(root, "basics")).toHaveLength(3)
    lesson(task({ solution: "kafka-metadata-shell.sh --snapshot s.log ls / 2>/dev/null\necho a | kcat -b localhost:9092 -P -t t\npsql -d shop -c 'select 1'" }))
    expect(lint(root, "basics")).toEqual([])
  })
  it("reads a heredoc body as file content, and leaves setup alone", () => {
    lesson(task({ solution: "cat > app.ts <<'EOF'\nexport const x = 1\nless is more\nEOF\nnode app.ts", setup: "export X=1" }))
    expect(lint(root, "basics")).toEqual([])
  })
})
