import { describe, expect, it } from "bun:test"

import { evaluateCheck, gradeCommand, gradeQuiz, normalizeCommand, normalizeOutput, seededOrder } from "../src/grading"
import type { CommandItem, QuizItem } from "../src/types"

describe("grading", () => {
  const cmd: CommandItem = { kind: "command", id: "c", question: "", accept: ["docker ps -a"], pattern: "^docker (ps|container ls) (-a|--all)$" }
  const quiz: QuizItem = {
    kind: "quiz",
    id: "q",
    question: "",
    multiple: true,
    shuffle: true,
    options: [
      { text: "a", correct: true },
      { text: "b", correct: false },
      { text: "c", correct: true },
    ],
  }

  it("normalizes typed commands", () => {
    expect(normalizeCommand("  $ docker   ps  -a ")).toBe("docker ps -a")
    expect(gradeCommand(cmd, "docker  ps -a")).toBe(true)
    expect(gradeCommand(cmd, "docker container ls --all")).toBe(true)
    expect(gradeCommand(cmd, "docker ps")).toBe(false)
    expect(gradeCommand(cmd, "")).toBe(false)
  })

  it("grades multiple choice as an exact set", () => {
    expect(gradeQuiz(quiz, [2, 0])).toBe(true)
    expect(gradeQuiz(quiz, [0])).toBe(false)
    expect(gradeQuiz(quiz, [0, 1, 2])).toBe(false)
  })

  it("evaluates checks by expect, match and exit code", () => {
    const ok = { code: 0, stdout: "exited 137\n", stderr: "" }
    expect(evaluateCheck({ name: "", run: "", expect: "exited 137" }, ok).ok).toBe(true)
    expect(evaluateCheck({ name: "", run: "", expect: "exited 0" }, ok)).toMatchObject({ ok: false, got: "exited 137" })
    expect(evaluateCheck({ name: "", run: "", match: "exited \\d+" }, ok).ok).toBe(true)
    expect(evaluateCheck({ name: "", run: "", match: "exited" }, ok).ok).toBe(false) // full match only
    expect(evaluateCheck({ name: "", run: "", match: "1\\n1" }, { code: 0, stdout: "1  \r\n1\n", stderr: "" }).ok).toBe(true)
    expect(evaluateCheck({ name: "", run: "" }, { code: 1, stdout: "", stderr: "boom" })).toMatchObject({ ok: false, got: "boom" })
    expect(evaluateCheck({ name: "", run: "", exit: 3 }, { code: 3, stdout: "", stderr: "" }).ok).toBe(true)
    expect(evaluateCheck({ name: "", run: "", expect: "x" }, { code: 137, stdout: "", stderr: "", timedOut: true }).reason).toMatch(/timed out/)
  })

  it("trims trailing whitespace per line", () => {
    expect(normalizeOutput("a  \r\nb\t\n\n")).toBe("a\nb")
  })

  it("shuffles deterministically", () => {
    const a = seededOrder(8, "seed")
    expect(seededOrder(8, "seed")).toEqual(a)
    expect([...a].sort()).toEqual([0, 1, 2, 3, 4, 5, 6, 7])
    expect(seededOrder(8, "other")).not.toEqual(a)
  })
})
