import { describe, expect, it } from "bun:test"

import { expandModuleRefs } from "../src/compiler/refs"

const numbers = new Map([
  ["ownership", 3],
  ["testing", 14],
])
const md = (s: string) => expandModuleRefs(s, "m/lesson.md", numbers)
const yml = (s: string) => expandModuleRefs(s, "m/exam.yaml", numbers)

describe("module references", () => {
  it("expands prose", () => {
    expect(md("See [[ownership]].")).toBe("See Module 3.")
  })
  it("skips inline code", () => {
    expect(md("Add a `[[bin]]` table, as [[testing]] shows.")).toBe("Add a `[[bin]]` table, as Module 14 shows.")
    expect(md("``a `[[bin]]` b`` and [[ownership]]")).toBe("``a `[[bin]]` b`` and Module 3")
  })
  it("skips code fences of every language that is not a kit block", () => {
    const src = '```toml\n[[bin]]\nname = "x"\n```\n```rust\nlet a = [[0]];\n```\n~~~console\n[[package]]\n~~~'
    expect(md(src)).toBe(src)
  })
  it("expands callout and diagram prose but not their inline code", () => {
    expect(md("```tip\nSee [[ownership]], not `[[bin]]`.\n```")).toBe("```tip\nSee Module 3, not `[[bin]]`.\n```")
    expect(md("```diagram x\nAs in [[testing]].\n```")).toBe("```diagram x\nAs in Module 14.\n```")
  })
  it("skips a code fence nested in a callout", () => {
    const src = "````warning\nRead [[ownership]].\n```toml\n[[bin]]\n```\n````"
    expect(md(src)).toBe("````warning\nRead Module 3.\n```toml\n[[bin]]\n```\n````")
  })
  it("expands the prose fields of kit items and skips their code fields", () => {
    const src = [
      "```task",
      "id: t",
      "goal: Like [[ownership]], add `[[bin]]`.",
      "checks:",
      "  - name: As in [[testing]]",
      "    run: |",
      "      grep -c '[[bin]]' Cargo.toml",
      '    expect: "[[bin]]"',
      "solution: |",
      "  printf '[[bin]]\\n' >> Cargo.toml",
      "hints:",
      "  - See [[testing]].",
      "```",
    ].join("\n")
    expect(md(src)).toBe(
      src.replace("Like [[ownership]]", "Like Module 3").replace("As in [[testing]]", "As in Module 14").replace("See [[testing]].", "See Module 14."),
    )
  })
  it("treats a whole .yaml file as kit YAML", () => {
    const src = "title: \"[[ownership]] exam\"\npractical:\n  tasks:\n    - id: p\n      setup: |\n        echo '[[bin]]'\n      goal: See [[testing]]."
    expect(yml(src)).toBe(src.replace("[[ownership]] exam", "Module 3 exam").replace("See [[testing]].", "See Module 14."))
  })
  it("skips a code fence inside a prose field of a kit item or an exam", () => {
    const task = "````task\nid: t\ngoal: |\n  Add this, as in [[ownership]]:\n  ```toml\n  [[bin]]\n  ```\n````"
    expect(md(task)).toBe(task.replace("[[ownership]]", "Module 3"))
    const exam = "questions:\n  - question: |\n      What does [[testing]] say?\n      ```rust\n      let a = [[0]];\n      ```\n    answer: 1"
    expect(yml(exam)).toBe(exam.replace("[[testing]]", "Module 14"))
  })
  it("still reports unknown modules in prose, with the line", () => {
    expect(() => md("one\nSee [[nope]].")).toThrow("names no module")
  })
})
