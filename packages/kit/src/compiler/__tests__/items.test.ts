import { describe, expect, it } from "bun:test"

import { compileChecklist, compileCommand, compileExercise, compileQuiz, compileTask } from "../items"

const task = (check: Record<string, unknown>, extra: Record<string, unknown> = {}) =>
  compileTask({ id: "t", title: "T", goal: "G", checks: [{ name: "c", run: "true", ...check }], ...extra }, "lesson.md", 1)

describe("check timeout", () => {
  it("keeps a whole number of seconds from 1 to 300", () => {
    expect(task({ timeout: 120 }).checks[0].timeout).toBe(120)
    expect(task({ timeout: 1 }).checks[0].timeout).toBe(1)
    expect(task({ timeout: 300 }).checks[0].timeout).toBe(300)
  })
  it("leaves it out when the check does not set it", () => {
    expect(task({}).checks[0].timeout).toBeUndefined()
  })
  for (const bad of [0, 301, 1.5, "60", -5])
    it(`refuses ${JSON.stringify(bad)}`, () => {
      expect(() => task({ timeout: bad })).toThrow('check "c": "timeout" must be a whole number of seconds from 1 to 300')
    })
})

describe("task folder", () => {
  it("keeps an absolute path", () => {
    expect(task({}, { folder: "/root/lab/minigrep" }).folder).toBe("/root/lab/minigrep")
  })
  for (const bad of ["lab/minigrep", "/root/lab/../etc", ""])
    it(`refuses ${JSON.stringify(bad)}`, () => {
      expect(() => task({}, { folder: bad })).toThrow('"folder" must be an absolute path without ".."')
    })
})

describe("unknown keys", () => {
  const quiz = (extra: Record<string, unknown>, option: Record<string, unknown> = {}) =>
    compileQuiz({ id: "q", question: "Q?", options: [{ text: "a", correct: true, ...option }, "b"], ...extra }, "lesson.md", 1)
  it("refuses a misspelled key, which would otherwise vanish from the page", () => {
    expect(() => quiz({ explanation: "why" })).toThrow('quiz "q": unknown key "explanation"; the keys are')
    expect(() => compileCommand({ id: "c", question: "Q?", accept: ["ls"], explanation: "why" }, "lesson.md", 1)).toThrow(
      'command "c": unknown key "explanation"',
    )
    expect(() => task({}, { hint: ["h"] })).toThrow('task "t": unknown key "hint"')
    expect(() => task({ expected: "x" })).toThrow('check "c": unknown key "expected"')
    expect(() => quiz({}, { id: "a" })).toThrow('quiz "q" option 1: unknown key "id"')
    expect(() =>
      compileExercise(
        { id: "e", title: "E", prompt: "P", file: "/f", checks: [{ name: "c", run: "true" }], lint: [{ name: "l", matches: "x" }] },
        "lesson.md",
        1,
      ),
    ).toThrow('exercise "e" lint 1: unknown key "matches"')
    expect(() => compileChecklist({ id: "k", title: "K", items: [{ id: "i", text: "T", done: true }] }, "lesson.md", 1)).toThrow(
      'checklist "k" item 1: unknown key "done"',
    )
  })
  it("keeps every key it knows, and an exam question's kind", () => {
    expect(quiz({ explain: "why", kind: "quiz", multiple: false, shuffle: false }, { why: "w" }).explain).toBe("why")
    expect(
      compileCommand({ id: "c", kind: "command", question: "Q?", accept: ["ls"], pattern: "^ls$", placeholder: "p", explain: "e" }, "lesson.md", 1).id,
    ).toBe("c")
    const full = task(
      { expect: "x", exit: 0, wait: 1, within: 2, timeout: 3, node: 1 },
      { setup: "s", solution: "s", folder: "/root", hints: ["h"], node: 1, optional: true },
    )
    expect(full.checks[0].within).toBe(2)
    expect(task({ match: "x" }).checks[0].match).toBe("x")
  })
})

describe("exercise hints", () => {
  const exercise = (extra: Record<string, unknown>) =>
    compileExercise({ id: "e", title: "E", prompt: "P", file: "/f", checks: [{ name: "c", run: "true" }], ...extra }, "lesson.md", 1)
  it("keeps them in order, as a task does", () => {
    expect(exercise({ hints: ["first", "second"] }).hints).toEqual(["first", "second"])
  })
  it("is an empty list without them", () => {
    expect(exercise({}).hints).toEqual([])
  })
})
