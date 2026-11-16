import { describe, expect, it } from "bun:test"
import { mkdtempSync, mkdirSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { check, clauses, lint, sources } from "../coverage"

function fixture(files: Record<string, string>): string {
  const root = mkdtempSync(join(tmpdir(), "cov-"))
  for (const [p, body] of Object.entries(files)) {
    const full = join(root, p)
    mkdirSync(join(full, ".."), { recursive: true })
    writeFileSync(full, body)
  }
  return root
}

const COVERAGE = `# Coverage

## Clauses (N3220)

| Clause | Title | Lesson |
| --- | --- | --- |
| \`6.2.5\` | Types | \`types-and-arithmetic/integer-types\` |
| \`6.5.16\` | Assignment | \`pointers/addresses-and-indirection\` |
`

describe("clauses", () => {
  it("names a clause with no owner and keeps the ones that have one", () => {
    const root = fixture({ "coverage.md": COVERAGE })
    const index = join(root, "idx.json")
    writeFileSync(
      index,
      JSON.stringify([
        { clause: "6.2.5", title: "Types" },
        { clause: "6.7.2", title: "Type specifiers" },
      ]),
    )
    const out = clauses(root, index)
    expect(out).toEqual(["clause 6.7.2 (Type specifiers) has no owner"])
  })
})

describe("check", () => {
  it("reports a clause the owning module never mentions, and nothing once it does", () => {
    const miss = fixture({
      "coverage.md": COVERAGE,
      "modules/pointers/addresses-and-indirection.md": "# Addresses\nNothing about assignment here.\n",
    })
    expect(check(miss, "pointers")).toEqual(["pointers: clause 6.5.16 (Assignment) is owned here but no lesson mentions it"])
    const ok = fixture({
      "coverage.md": COVERAGE,
      "modules/pointers/addresses-and-indirection.md": "# Addresses\nSee 6.5.16 for assignment.\n",
    })
    expect(check(ok, "pointers")).toEqual([])
  })
})

describe("sources", () => {
  it("reports a course resource no lesson cites", () => {
    const root = fixture({
      "course.yaml": "resources:\n  - url: https://beej.us/guide/bgc/\n  - url: https://example.com/unused\n",
      "modules/getting-started/the-toolchain.md": "sources:\n  - url: https://beej.us/guide/bgc/html/\n",
    })
    expect(sources(root)).toEqual(["no lesson cites the resource https://example.com/unused"])
  })
})

describe("lint", () => {
  function withTask(solution: string, checks = "") {
    return fixture({
      "modules/m/l.md":
        "# L\n\n```task\nid: t\ntitle: T\ngoal: g\nsolution: |\n" +
        solution
          .split("\n")
          .map((s) => "  " + s)
          .join("\n") +
        "\n" +
        (checks ? "checks:\n" + checks : "checks:\n  - name: c\n    run: echo ok\n    expect: ok\n") +
        "\n```\n",
    })
  }

  it("flags a bare server with no bound, passes a bounded one", () => {
    expect(lint(withTask("cd d\n./server"), "m")).toEqual(["l t: solution runs a command that never returns: ./server"])
    expect(lint(withTask("cd d\ntimeout 5 ./server &"), "m")).toEqual([])
  })

  it("flags a debugger left at its prompt, passes a batch one", () => {
    expect(lint(withTask("gdb ./prog"), "m")[0]).toContain("never returns")
    expect(lint(withTask("gdb -batch -ex run ./prog"), "m")).toEqual([])
  })

  it("flags an editor, a pager and an export", () => {
    expect(lint(withTask("vim src/main.c"), "m")[0]).toContain("opens an editor")
    expect(lint(withTask("less out.txt"), "m")[0]).toContain("opens a pager")
    expect(lint(withTask("export CC=clang"), "m")[0]).toContain("exports a variable")
  })

  it("does not flag file content inside a heredoc", () => {
    expect(lint(withTask("cat > src/main.c <<'C'\nint main(void){ return 0; }\nless\nvim\nC\ncy-build ."), "m")).toEqual([])
  })

  it("flags a check that sleeps, passes a polling loop", () => {
    const sleeps = "  - name: c\n    run: sleep 2; cy-run .\n    expect: ok"
    const polls = "  - name: c\n    run: i=0; until cy-run . >/dev/null; do sleep 0.2; i=$((i+1)); [ $i -gt 20 ] && break; done; echo ok\n    expect: ok"
    expect(lint(withTask("cy-build .", sleeps), "m")[0]).toContain("sleeps a fixed time")
    expect(lint(withTask("cy-build .", polls), "m")).toEqual([])
  })
})
