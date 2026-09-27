import fs from "node:fs"
import path from "node:path"
import { describe, expect, it } from "bun:test"

import { compileCourse, compileExam, compileLesson, ContentError, expandIncludes, lessonMinutes } from "../src/compiler"
import { evaluateCheck, gradeCommand, gradeQuiz, normalizeCommand, normalizeOutput, seededOrder } from "../src/grading"
import type { CommandItem, QuizItem } from "../src/types"

const DIAGRAM_NAMES = ["container-vs-vm"]

const lesson = (body: string, fm = "id: x\ntitle: X") => compileLesson(`---\n${fm}\n---\n${body}`, "x.md")

describe("compileLesson", () => {
  it("splits markdown, callouts, diagrams and items", () => {
    const l = lesson(
      [
        "Intro text",
        "```sh",
        "docker ps",
        "```",
        "```tip Watch out",
        "Be **careful**.",
        "```",
        "```diagram container-vs-vm",
        "A caption",
        "```",
        "```quiz",
        "id: q1",
        "question: Pick one",
        "options:",
        "  - wrong",
        "  - text: right",
        "    correct: true",
        "```",
        "Outro",
      ].join("\n"),
    )
    expect(l.blocks.map((b) => b.kind)).toEqual(["markdown", "callout", "diagram", "quiz", "markdown"])
    expect(l.blocks[0]).toMatchObject({ kind: "markdown", md: "Intro text\n```sh\ndocker ps\n```" })
    expect(l.blocks[1]).toMatchObject({ tone: "tip", title: "Watch out", md: "Be **careful**." })
    expect(l.blocks[2]).toMatchObject({ name: "container-vs-vm", caption: "A caption" })
    expect(l.blocks[3]).toMatchObject({ kind: "quiz", multiple: false, options: [{ correct: false }, { correct: true }] })
  })

  it("reports the file and line of broken content", () => {
    expect(() => lesson("```quiz\nid: q\nquestion: Q\noptions: [a, b]\n```")).toThrow(/x\.md:5: quiz "q" has no option marked correct/)
    expect(() => lesson("text", "title: no id")).toThrow(ContentError)
    expect(() => lesson("```quiz\nid: [unclosed\n```")).toThrow(/invalid YAML/)
    expect(() => lesson("```sh\nno end")).toThrow(/unclosed code fence/)
  })

  it("rejects duplicate ids, bad regexes and inconsistent command answers", () => {
    const q = "```quiz\nid: same\nquestion: Q\noptions:\n  - text: a\n    correct: true\n  - b\n```\n"
    expect(() => lesson(q + q)).toThrow(/duplicate item id "same"/)
    expect(() => lesson("```task\nid: t\ntitle: T\ngoal: G\nchecks:\n  - name: c\n    run: 'true'\n    match: '('\n```")).toThrow(/not a valid regular expression/)
    expect(() => lesson("```command\nid: c\nquestion: Q\naccept: [docker ps -a]\npattern: '^docker ps$'\n```")).toThrow(/does not match its own pattern/)
  })

  it("knows its diagrams when told", () => {
    expect(() => compileLesson("---\nid: x\ntitle: X\n---\n```diagram nope\n```", "x.md", { diagrams: DIAGRAM_NAMES })).toThrow(/unknown diagram "nope"/)
  })

  it("keeps a quiz fence inside a longer fence as plain code", () => {
    const l = lesson("````md\n```quiz\nnot parsed\n```\n````")
    expect(l.blocks).toHaveLength(1)
    expect(l.blocks[0].kind).toBe("markdown")
  })

  it("reads sources and resources, and rejects bad links", () => {
    const fm = (res: string) =>
      `id: x\ntitle: X\nsources:\n  - title: Run\n    url: https://docs.docker.com/engine/containers/run/\nresources:\n${res}`
    const ok = lesson("Body", fm("  - title: namespaces(7)\n    url: https://man7.org/linux/man-pages/man7/namespaces.7.html\n    kind: reference\n    note: The kernel side."))
    expect(ok.sources).toEqual([{ title: "Run", url: "https://docs.docker.com/engine/containers/run/" }])
    expect(ok.resources).toEqual([{ title: "namespaces(7)", url: "https://man7.org/linux/man-pages/man7/namespaces.7.html", kind: "reference", note: "The kernel side." }])
    expect(() => lesson("B", fm("  - title: A\n    url: https://example.com/a\n    kind: podcast"))).toThrow(/kind "podcast"/)
    expect(() => lesson("B", fm("  - title: A\n    url: http://example.com/a\n    kind: article"))).toThrow(/https/)
    expect(() => lesson("B", fm("  - title: A\n    url: https://docs.docker.com/engine/containers/run\n    kind: docs"))).toThrow(/listed twice/)
    expect(() => lesson("B", fm("  - title: A\n    url: https://example.com/a\n    kind: article\n    note: See [this](https://x.y)"))).toThrow(/cannot contain links/)
  })

  it("reads minutes from frontmatter", () => {
    expect(lessonMinutes("---\nid: x\ntitle: X\nminutes: 7\n---\n", "x.md")).toBe(7)
  })
})

describe("grading", () => {
  const cmd: CommandItem = { kind: "command", id: "c", question: "", accept: ["docker ps -a"], pattern: "^docker (ps|container ls) (-a|--all)$" }
  const quiz: QuizItem = { kind: "quiz", id: "q", question: "", multiple: true, shuffle: true, options: [{ text: "a", correct: true }, { text: "b", correct: false }, { text: "c", correct: true }] }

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

describe("expandIncludes", () => {
  const files: Record<string, string> = { "m/shared/a.sh": "echo a\n\necho b\n", "m/shared/outer.sh": "@include inner.sh\necho outer", "m/shared/inner.sh": "echo inner" }
  const read = (p: string) => {
    if (!(p in files)) throw new Error("missing")
    return files[p]
  }
  it("indents included lines and keeps blank lines empty", () => {
    expect(expandIncludes("setup: |\n  @include shared/a.sh\n  echo c", "m/x.md", read)).toBe("setup: |\n  echo a\n\n  echo b\n  echo c")
  })
  it("resolves nested includes relative to the including file", () => {
    expect(expandIncludes("@include shared/outer.sh", "m/x.md", read)).toBe("echo inner\necho outer")
  })
  it("rejects missing files and paths outside the folder", () => {
    expect(() => expandIncludes("  @include shared/nope.sh", "m/x.md", read)).toThrow(/x.md:1: @include "shared\/nope.sh": file not found/)
    expect(() => expandIncludes("@include ../y.sh", "m/x.md", read)).toThrow(/inside the lesson's folder/)
  })
  it("leaves text without directives alone", () => {
    expect(expandIncludes("a @include b", "m/x.md", read)).toBe("a @include b")
  })
})

describe("course content", () => {
  const root = path.resolve(import.meta.dir, "../../../courses")
  for (const course of fs.readdirSync(root)) {
    const cdir = path.join(root, course)
    const mdir = path.join(cdir, "modules")
    it(`${course} compiles`, async () => {
      const { DIAGRAM_NAMES: names } = await import(path.join(cdir, "diagrams/names.ts"))
      const lessons = new Map<string, { minutes: number }>()
      const exams = new Set<string>()
      for (const m of fs.readdirSync(mdir, { withFileTypes: true })) {
        if (!m.isDirectory()) continue
        for (const f of fs.readdirSync(path.join(mdir, m.name))) {
          if (!f.endsWith(".md") && f !== "exam.yaml") continue
          const full = path.join(mdir, m.name, f)
          const src = expandIncludes(fs.readFileSync(full, "utf8"), full, (p) => fs.readFileSync(p, "utf8"))
          if (f.endsWith(".md")) {
            const l = compileLesson(src, f, { diagrams: names })
            expect(l.id).toBe(f.replace(/\.md$/, ""))
            lessons.set(`${m.name}/${l.id}`, { minutes: l.minutes })
          } else if (f === "exam.yaml") {
            const e = compileExam(src, f)
            expect(e.questions.length).toBeGreaterThanOrEqual(e.draw)
            exams.add(m.name)
          }
        }
      }
      const outline = compileCourse(fs.readFileSync(path.join(cdir, "course.yaml"), "utf8"), "course.yaml", lessons, exams)
      expect(outline.id).toBe(course)
      // every lesson file is listed in the outline
      const listed = new Set(outline.modules.flatMap((m) => m.lessons.map((l) => `${m.id}/${l.id}`)))
      for (const k of lessons.keys()) expect(listed.has(k), `${k} is missing from course.yaml`).toBe(true)
    })
  }
})
