import { describe, expect, it } from "bun:test"

import {
  checkTimeoutMs,
  evaluateCheck,
  exerciseFileMode,
  gradeCommand,
  gradeQuiz,
  normalizeCommand,
  normalizeOutput,
  runCheck,
  seededOrder,
} from "../src/grading"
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

  describe("runCheck", () => {
    /** a fake clock, and an exec that prints the given outputs in turn */
    const setup = (outputs: string[]) => {
      let t = 0
      const slept: number[] = []
      const clock = {
        now: () => t,
        sleep: async (ms: number) => {
          slept.push(ms)
          t += ms
        },
      }
      const runs: string[] = []
      const exec = async (cmd: string) => ({ code: 0, stdout: outputs[Math.min(runs.push(cmd), outputs.length) - 1], stderr: "" })
      return { clock, slept, runs, exec }
    }

    it("runs once without within, after wait", async () => {
      const f = setup(["2/3", "3/3"])
      expect(await runCheck({ name: "", run: "ls", expect: "3/3", wait: 3 }, f.exec, f.clock)).toMatchObject({ ok: false, got: "2/3" })
      expect(f.runs).toEqual(["ls"])
      expect(f.slept[0]).toBe(3000)
    })

    it("runs again every 2 s until the check passes", async () => {
      const f = setup(["1/3", "2/3", "3/3"])
      expect(await runCheck({ name: "", run: "ls", expect: "3/3", within: 30 }, f.exec, f.clock)).toEqual({ ok: true })
      expect(f.runs.length).toBe(3)
    })

    it("gives up after within seconds, with the last output", async () => {
      const f = setup(["1/3", "2/3"])
      expect(await runCheck({ name: "", run: "ls", expect: "3/3", within: 5 }, f.exec, f.clock)).toMatchObject({ ok: false, got: "2/3" })
      expect(f.runs.length).toBe(3) // at 0, 2 and 4 s; a run at 6 s would be past the 5 s
    })

    it("throws what exec throws, without retrying", async () => {
      const f = setup([])
      const failing = async () => Promise.reject(new Error("runner gone"))
      await expect(runCheck({ name: "", run: "ls", within: 30 }, failing, f.clock)).rejects.toThrow("runner gone")
    })
  })

  it("trims trailing whitespace per line", () => {
    expect(normalizeOutput("a  \r\nb\t\n\n")).toBe("a\nb")
  })

  it("makes shell exercises executable", () => {
    expect(exerciseFileMode({ lang: "shell", file: "/root/.docker/cli-plugins/docker-hi" })).toBe(0o755)
    expect(exerciseFileMode({ lang: "text", file: "/root/lab/run.sh" })).toBe(0o755)
    expect(exerciseFileMode({ lang: "python", file: "/root/lab/cleanup.py" })).toBe(0o644)
  })

  it("shuffles deterministically", () => {
    const a = seededOrder(8, "seed")
    expect(seededOrder(8, "seed")).toEqual(a)
    expect([...a].sort()).toEqual([0, 1, 2, 3, 4, 5, 6, 7])
    expect(seededOrder(8, "other")).not.toEqual(a)
  })
})

describe("checkTimeoutMs", () => {
  it("gives a check 30 seconds unless it sets timeout", () => {
    expect(checkTimeoutMs({})).toBe(30_000)
    expect(checkTimeoutMs({ timeout: 120 })).toBe(120_000)
  })
})
