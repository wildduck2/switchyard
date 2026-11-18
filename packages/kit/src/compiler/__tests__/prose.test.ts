import { describe, expect, it } from "bun:test"

import { compileCourse, compileExam, compileLesson, courseResources } from "../index"

const D = "—"
const lesson =
  (body: string, fm = "id: x\ntitle: X") =>
  () =>
    compileLesson(`---\n${fm}\n---\n${body}`, "x.md")

describe("an em dash in a lesson", () => {
  it("is refused in the text, named with its line and the words around it", () => {
    expect(lesson(`Intro.\n\nThe build fails ${D} that is the point.`)).toThrow(`x.md:7: an em dash in prose: "The build fails ${D} that is the point."`)
  })

  it("is refused in a heading and a callout", () => {
    expect(lesson(`## Stop guessing ${D} ask the compiler`)).toThrow(/x\.md:5: an em dash in prose/)
    expect(lesson(`\`\`\`mistakes\n- **Term** ${D} what it does\n\`\`\``)).toThrow(/x\.md:6: an em dash in prose/)
  })

  it("is refused in the frontmatter's title, summary, objectives and resource notes", () => {
    expect(lesson("Body", `id: x\ntitle: A ${D} B`)).toThrow(/x\.md:3: an em dash in prose/)
    expect(lesson("Body", `id: x\ntitle: X\nsummary: "One ${D} two"`)).toThrow(/x\.md:4: an em dash in prose/)
    expect(lesson("Body", `id: x\ntitle: X\nobjectives:\n  - Read it ${D} then run it`)).toThrow(/x\.md:5: an em dash in prose/)
    expect(
      lesson("Body", `id: x\ntitle: X\nresources:\n  - title: Docs\n    url: https://example.com\n    kind: docs\n    note: "Short ${D} and sweet"`),
    ).toThrow(/x\.md:8: an em dash in prose/)
  })

  it("is refused in what a learner reads in a quiz, a task and a checklist", () => {
    const quiz = (field: string) => lesson(`\`\`\`quiz\nid: q\nquestion: Q\noptions: [a, { text: b, correct: true }]\n${field}\n\`\`\``)
    expect(quiz(`explain: "A ${D} B"`)).toThrow(/an em dash in prose: "A — B"/)
    expect(lesson(`\`\`\`quiz\nid: q\nquestion: Q\noptions: [a, { text: "b ${D} c", correct: true }]\n\`\`\``)).toThrow(/an em dash in prose/)
    const task = (fields: string) => lesson(`\`\`\`task\nid: t\ntitle: T\ngoal: G\n${fields}\n\`\`\``)
    expect(task(`hints:\n  - "Look ${D} closer"\nchecks:\n  - { name: c, run: "true" }`)).toThrow(/an em dash in prose: "Look — closer"/)
    expect(task(`checks:\n  - { name: "Ran ${D} cleanly", run: "true" }`)).toThrow(/an em dash in prose/)
    expect(lesson(`\`\`\`checklist\nid: c\ntitle: C\nitems: [{ id: a, text: "Done ${D} twice" }]\n\`\`\``)).toThrow(/an em dash in prose/)
  })

  it("is allowed in code: a fence, an inline span, and a task's setup, solution and checks", () => {
    const l = lesson(
      [
        "Rust counts `—` as one character but three bytes.",
        "1. Run the doctor:",
        "",
        "    ```console",
        `    $ docker sandbox doctor ${D} quiet`,
        "    ```",
        "```console",
        "$ docker sandbox doctor",
        `✗ Authentication ${D} not signed in`,
        "```",
        "```task",
        "id: t",
        "title: T",
        "goal: Print the line.",
        "setup: |",
        `  echo "a ${D} b" > /tmp/in`,
        "checks:",
        `  - { name: c, run: "cat /tmp/out", expect: "a ${D} b" }`,
        "solution: |",
        `  printf 'a ${D} b\\n' > /tmp/out`,
        "```",
      ].join("\n"),
    )
    expect(l).not.toThrow()
  })
})

describe("an em dash outside lessons", () => {
  it("is refused in an exam's questions, options, explanations and practical", () => {
    const exam = (q: string, practical = "  checklist: { id: pc, title: Do it, items: [{ id: a, text: A }] }\n") =>
      `id: e\ntitle: E\nquestions:\n${q}practical:\n${practical}`
    const q = (s: string) => `  - id: q\n    question: ${s}\n    options: [a, { text: b, correct: true }]\n`
    expect(() => compileExam(exam(q(`"Which ${D} and why?"`)), "e.yaml", { sandbox: null })).toThrow(/e\.yaml:5: an em dash in prose/)
    expect(() =>
      compileExam(exam(q("Q"), `  intro: "Two parts ${D} both count"\n  checklist: { id: pc, title: Do it, items: [{ id: a, text: A }] }\n`), "e.yaml", {
        sandbox: null,
      }),
    ).toThrow(/an em dash in prose/)
    expect(() => compileExam(exam(q("Q")), "e.yaml", { sandbox: null })).not.toThrow()
  })

  it("is refused in course.yaml's titles, tagline, description, outcomes and resources", () => {
    const course =
      (extra: string, mod = "M") =>
      () =>
        compileCourse(
          `id: c\ntitle: C\nicon: docker\n${extra}modules:\n  - { id: m, title: "${mod}", lessons: [] }\n`,
          "course.yaml",
          new Map(),
          new Set(),
          new Map(),
        )
    expect(course(`tagline: "Fast ${D} and small"\n`)).toThrow(/course\.yaml:4: an em dash in prose/)
    expect(course("", `Basics ${D} first`)).toThrow(/an em dash in prose/)
    expect(course("")).not.toThrow()
    expect(() => courseResources(`resources:\n  - { title: "Docs ${D} all", url: "https://example.com", kind: docs }\n`, "course.yaml")).toThrow(
      /an em dash in prose/,
    )
  })
})
