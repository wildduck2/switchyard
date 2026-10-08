import { describe, expect, it } from "bun:test"

import { compileLesson, ContentError, lessonHead } from "../src/compiler"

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
    expect(() => lesson("```task\nid: t\ntitle: T\ngoal: G\nchecks:\n  - name: c\n    run: 'true'\n    match: '('\n```")).toThrow(
      /not a valid regular expression/,
    )
    expect(() => lesson("```command\nid: c\nquestion: Q\naccept: [docker ps -a]\npattern: '^docker ps$'\n```")).toThrow(/does not match its own pattern/)
  })

  it("bounds a check's wait and within", () => {
    const check = (extra: string) => lesson(`\`\`\`task\nid: t\ntitle: T\ngoal: G\nchecks:\n  - { name: c, run: 'true', ${extra} }\n\`\`\``)
    expect(check("wait: 2, within: 30").blocks[0]).toMatchObject({ checks: [{ wait: 2, within: 30 }] })
    expect(() => check("within: 0")).toThrow(/check "c": "within" must be a positive number of seconds, at most 120/)
    expect(() => check("within: 600")).toThrow(/at most 120/)
    expect(() => check("wait: soon")).toThrow(/"wait" must be/)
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
    const fm = (res: string) => `id: x\ntitle: X\nsources:\n  - title: Run\n    url: https://docs.docker.com/engine/containers/run/\nresources:\n${res}`
    const ok = lesson(
      "Body",
      fm("  - title: namespaces(7)\n    url: https://man7.org/linux/man-pages/man7/namespaces.7.html\n    kind: reference\n    note: The kernel side."),
    )
    expect(ok.sources).toEqual([{ title: "Run", url: "https://docs.docker.com/engine/containers/run/" }])
    expect(ok.resources).toEqual([
      { title: "namespaces(7)", url: "https://man7.org/linux/man-pages/man7/namespaces.7.html", kind: "reference", note: "The kernel side." },
    ])
    expect(() => lesson("B", fm("  - title: A\n    url: https://example.com/a\n    kind: podcast"))).toThrow(/kind "podcast"/)
    expect(() => lesson("B", fm("  - title: A\n    url: http://example.com/a\n    kind: article"))).toThrow(/https/)
    expect(() => lesson("B", fm("  - title: A\n    url: https://docs.docker.com/engine/containers/run\n    kind: docs"))).toThrow(/listed twice/)
    expect(() => lesson("B", fm("  - title: A\n    url: https://example.com/a\n    kind: article\n    note: See [this](https://x.y)"))).toThrow(
      /cannot contain links/,
    )
  })

  it("reads the lesson head", () => {
    expect(lessonHead("---\nid: x\ntitle: X\nminutes: 7\nsandbox: none\n---\n", "x.md")).toEqual({ minutes: 7, sandbox: "none" })
    expect(lessonHead("---\nid: x\ntitle: X\n---\n", "x.md")).toEqual({ minutes: 10 })
    expect(() => lessonHead("---\nid: x\ntitle: X\nsandbox: { image: x }\n---\n", "x.md")).toThrow(/x.md:2: sandbox: unknown key "image"/)
  })
})

const one = { profile: "docker", nodes: 1 }
const three = { profile: "docker", nodes: 3 }

describe("course format v2 blocks", () => {
  it("compiles a checklist and rejects duplicate entry ids", () => {
    const l = lesson("```checklist\nid: c1\ntitle: Settings\nitems:\n  - id: mem\n    text: Set **memory**\n  - id: cpu\n    text: Set CPUs\n```")
    expect(l.blocks[0]).toEqual({
      kind: "checklist",
      id: "c1",
      title: "Settings",
      intro: undefined,
      items: [
        { id: "mem", text: "Set **memory**" },
        { id: "cpu", text: "Set CPUs" },
      ],
    })
    expect(() => lesson("```checklist\nid: c1\ntitle: T\nitems:\n  - { id: a, text: x }\n  - { id: a, text: y }\n```")).toThrow(/duplicate checklist item "a"/)
    expect(() => lesson("```checklist\nid: c1\ntitle: T\n```")).toThrow(/at least one item/)
  })

  it("rejects a nested fence that would end a callout or item early", () => {
    // A ```console inside a ```mistakes does not close it; the block ends at the next bare fence
    // and everything after is swallowed, which once dropped a whole task from a lesson.
    const nested = ["```mistakes", "- **A claim.** Proof:", "```console", "$ echo hi", "```", "", "prose", "```"].join("\n")
    expect(() => lesson(nested)).toThrow(/nested ``` fence, which ends the block early/)
    expect(() => lesson(["```quiz", "id: q", "question: Q?", "```sh", "x", "```", "```"].join("\n"))).toThrow(/ends the block early/)
    // a longer outer fence is the way to nest one, and must still compile
    const escaped = lesson(["````mistakes", "- **A claim.** Proof:", "```console", "$ echo hi", "```", "````"].join("\n"))
    expect(escaped.blocks[0]).toMatchObject({ kind: "callout", tone: "mistakes" })
    expect(escaped.blocks[0]).toHaveProperty("md", expect.stringContaining("```console"))
  })

  it("bounds node on tasks, checks and sh fences by the effective requirement", () => {
    const task = (extra: string) => `\`\`\`task\nid: t\ntitle: T\ngoal: G\n${extra}checks:\n  - name: c\n    run: "true"\n    node: 2\n\`\`\``
    expect(compileLesson(`---\nid: x\ntitle: X\n---\n${task("node: 3\n")}`, "x.md", { sandbox: three }).blocks[0]).toMatchObject({
      node: 3,
      checks: [{ node: 2 }],
    })
    expect(() => compileLesson(`---\nid: x\ntitle: X\n---\n${task("")}`, "x.md", { sandbox: one })).toThrow(
      /x.md:\d+: check "c" uses node 2, but this lesson's sandbox has 1 node/,
    )
    expect(() => compileLesson(`---\nid: x\ntitle: X\n---\n${task("node: 4\n")}`, "x.md", { sandbox: three })).toThrow(/task "t" uses node 4/)
    expect(() => compileLesson(`---\nid: x\ntitle: X\n---\n${task("node: 0\n")}`, "x.md")).toThrow(/"node" must be a whole number from 1 to 9/)
    expect(() => compileLesson("---\nid: x\ntitle: X\n---\n```sh node=3\nls\n```", "x.md", { sandbox: three })).not.toThrow()
    expect(() => compileLesson("---\nid: x\ntitle: X\n---\n```sh node=2\nls\n```", "x.md", { sandbox: one })).toThrow(/x.md:5: .*node 2/)
  })

  it("marks optional items and forbids tasks without a sandbox", () => {
    const t = "```task\nid: t\ntitle: T\ngoal: G\noptional: true\nchecks:\n  - { name: c, run: 'true' }\n```"
    expect(compileLesson(`---\nid: x\ntitle: X\n---\n${t}`, "x.md", { sandbox: one }).blocks[0]).toMatchObject({ optional: true })
    expect(() => compileLesson(`---\nid: x\ntitle: X\n---\n${t}`, "x.md", { sandbox: null })).toThrow(/has no sandbox/)
  })
})
