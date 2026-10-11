import { describe, expect, it } from "bun:test"
import { buildExam, buildLesson, buildResources, checkCourse, type Fs, readOutline } from "../build"
import { parseProfile } from "../profile"

const profile = parseProfile(
  "name: docker\ntitle: D\ndescription: d\nbase: b\nprepare: p\nentrypoint: [x]\nshell: [sh]\nready: { run: 'true' }\nreset: 'true'\nnodes: { default: 1, max: 3 }",
  "p.yaml",
)
const env = { folder: "demo", prefix: "courses/demo", profiles: new Map([["docker", profile]]) }
const mem = (files: Record<string, string>): Fs => ({
  files: () => Object.keys(files),
  read: (p) => {
    if (!(p in files)) throw new Error("missing")
    return files[p]
  },
})
const course =
  "id: demo\ntitle: Demo\nicon: docker\nsandbox: { profile: docker, nodes: 1 }\nmodules:\n  - id: one\n    title: One\n    lessons:\n      - { id: hello, title: Hello }\n  - id: swarm\n    title: Swarm\n    sandbox: { nodes: 3 }\n    lessons:\n      - { id: join, title: Join }\n"
const lesson = (id: string, body = "Hi") => `---\nid: ${id}\ntitle: T\n---\n${body}\n`

describe("build", () => {
  it("reads the outline and compiles lessons with their effective sandbox", () => {
    const fs = mem({
      "course.yaml": course,
      "diagrams/names.json": "[]",
      "modules/one/hello.md": lesson("hello"),
      "modules/swarm/join.md": lesson("join", "```sh node=3\ndocker swarm join\n```"),
    })
    const src = readOutline(fs, env)
    expect(src.course.modules[1].lessons[0]).toMatchObject({ ready: true, sandbox: { nodes: 3 } })
    expect(buildLesson(src, "swarm/join", fs, env).id).toBe("join")
  })
  it("reports file:line errors with the course prefix, one per file", () => {
    const fs = mem({
      "course.yaml": course,
      "diagrams/names.json": "[]",
      "modules/one/hello.md": lesson("hello", "```sh node=2\nls\n```\n```diagram nope\n```"),
      "modules/swarm/join.md": lesson("wrong-id"),
      "modules/one/stray.md": lesson("stray"),
    })
    const { errors } = checkCourse(fs, env)
    expect(errors).toEqual([
      expect.stringMatching(/^courses\/demo\/modules\/one\/hello\.md:5: .*node 2/),
      expect.stringMatching(/^courses\/demo\/modules\/one\/stray\.md: .*not listed in course\.yaml/),
      expect.stringMatching(/^courses\/demo\/modules\/swarm\/join\.md:2: .*must match the file name/),
    ])
  })
  it("rejects a course whose id does not match its folder, and unknown profiles", () => {
    expect(checkCourse(mem({ "course.yaml": course.replace("id: demo", "id: other") }), env).errors[0]).toMatch(
      /courses\/demo\/course\.yaml: id "other" must match its folder "demo"/,
    )
    expect(checkCourse(mem({ "course.yaml": course.replace("profile: docker", "profile: k8s") }), env).errors[0]).toMatch(/unknown sandbox profile "k8s"/)
  })
  it("numbers [[module]] references by the outline, and rejects unknown ones", () => {
    const fs = mem({
      "course.yaml": course.replace("title: Swarm", "title: Swarm\n    outcome: Scale what [[one]] built."),
      "modules/one/hello.md": "---\nid: hello\ntitle: T\nsummary: [[swarm]] builds on it.\n---\nSee [[swarm]]. `[[ -n $x ]]` is left alone.\n",
      "modules/swarm/join.md": lesson("join", "As in [[nope]]."),
    })
    const src = readOutline(fs, env)
    expect(src.course.modules[1].outcome).toBe("Scale what Module 1 built.")
    expect(buildLesson(src, "one/hello", fs, env).summary).toBe("Module 2 builds on it.")
    expect(buildLesson(src, "one/hello", fs, env).blocks[0]).toMatchObject({
      kind: "markdown",
      md: expect.stringContaining("See Module 2. `[[ -n $x ]]`"),
    })
    expect(() => buildLesson(src, "swarm/join", fs, env)).toThrow(/join\.md:5: \[\[nope\]\] names no module in course\.yaml/)
  })
  it("rejects a [[module]] reference to the module the lesson is already in", () => {
    // it would expand to the number of the module the reader is standing in: "(Module 1's systemd
    // lesson)" inside Module 1. The course.yaml outcome above keeps [[one]] legal outside a lesson.
    const fs = mem({ "course.yaml": course, "modules/one/hello.md": lesson("hello", "As in [[one]].") })
    expect(() => buildLesson(readOutline(fs, env), "one/hello", fs, env)).toThrow(/hello\.md:5: \[\[one\]\] is the module this file is already in/)
  })
  it("lets an exam title itself with its own module, which reads as a label", () => {
    // every exam.yaml is titled "[[its-own-module]] exam: …", rendering as "Module 1 exam: One".
    const fs = mem({
      "course.yaml": course,
      "modules/one/exam.yaml":
        "id: e\ntitle: '[[one]] exam: One'\nquestions:\n  - id: q\n    question: Q\n    options: [a, { text: b, correct: true }]\npractical:\n  tasks:\n    - id: t\n      title: T\n      goal: G\n      checks: [{ name: c, run: 'true' }]\n",
    })
    expect(buildExam(readOutline(fs, env), "one", fs, env, []).title).toBe("Module 1 exam: One")
  })
  it("expands includes relative to the module folder", () => {
    const fs = mem({
      "course.yaml": course,
      "modules/one/hello.md": lesson("hello"),
      "modules/one/exam.yaml":
        "id: e\ntitle: E\nquestions:\n  - id: q\n    question: Q\n    options: [a, { text: b, correct: true }]\npractical:\n  tasks:\n    - id: t\n      title: T\n      goal: G\n      setup: |\n        @include shared/setup.sh\n      checks: [{ name: c, run: 'true' }]\n",
      "modules/one/shared/setup.sh": "echo hi\n",
    })
    const seen: string[] = []
    expect(buildExam(readOutline(fs, env), "one", fs, env, seen).practical.tasks[0].setup).toBe("echo hi")
    expect(seen).toEqual(["modules/one/shared/setup.sh"])
  })
  it("indexes course and lesson links in outline order", () => {
    const links = "---\nid: hello\ntitle: T\nsources: [https://docs.docker.com/engine/]\n---\nHi\n"
    const fs = mem({
      "course.yaml": `${course}resources:\n  - { title: Docs, url: https://docs.docker.com/, kind: docs }\n`,
      "modules/one/hello.md": links,
      "modules/swarm/join.md": lesson("join"),
    })
    const idx = buildResources(readOutline(fs, env), fs, env)
    expect(idx.general.map((r) => r.title)).toEqual(["Docs"])
    expect(idx.lessons.map((l) => `${l.module}/${l.lesson}:${l.sources.length}`)).toEqual(["one/hello:1", "swarm/join:0"])
  })
})
