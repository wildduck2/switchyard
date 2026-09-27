import { describe, expect, it } from "bun:test"

import { compileLesson, ContentError, lessonMinutes } from "../src/compiler"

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
