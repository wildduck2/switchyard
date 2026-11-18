import { expect, it } from "bun:test"

import { compileCourse } from "../index"

const P = new Map([["docker", { nodes: { max: 3 } }]])
const yaml = (mods: string, top = "sandbox: { profile: docker, nodes: 1 }", icon = "icon: docker\n") => `id: c\ntitle: C\n${icon}${top}\nmodules:\n${mods}`
const heads = (...keys: string[]) => new Map(keys.map((k) => [k, { minutes: 5 }]))

it("resolves status, order, parts, aliases and sandbox per module and lesson", () => {
  const c = compileCourse(
    yaml(
      "  - id: basics\n    part: Foundations\n    aliases: [m01]\n    title: B\n    lessons:\n      - { id: a, title: A }\n      - { id: b, title: B, aliases: [m09/old-b] }\n  - id: swarm\n    title: S\n    sandbox: { nodes: 3 }\n    lessons:\n      - { id: s, title: S }\n",
    ),
    "course.yaml",
    new Map([
      ["basics/a", { minutes: 5 }],
      ["basics/b", { minutes: 5, sandbox: "none" as const }],
      ["swarm/s", { minutes: 5 }],
    ]),
    new Set(["basics"]),
    P,
  )
  expect(c).toMatchObject({ status: "published", order: 100, sandbox: { profile: "docker", nodes: 1 } })
  expect(c.modules[0]).toMatchObject({ part: "Foundations", aliases: ["m01"], sandbox: { nodes: 1 }, hasExam: true })
  expect(c.modules[0].lessons[0]).toMatchObject({ ready: true, aliases: [], sandbox: { profile: "docker", nodes: 1 } })
  expect(c.modules[0].lessons[1]).toMatchObject({ aliases: ["m09/old-b"], sandbox: null })
  expect(c.modules[1].lessons[0].sandbox).toEqual({ profile: "docker", nodes: 3 })
})

it("gives planned lessons the module's sandbox and reads draft and order", () => {
  const c = compileCourse(
    yaml("  - id: m\n    title: M\n    lessons: [{ id: later, title: Later }]\n", "status: draft\norder: 5\nsandboxNotes: Runs locally.\nsandbox: none"),
    "course.yaml",
    heads(),
    new Set(),
    P,
  )
  expect(c).toMatchObject({ status: "draft", order: 5, sandbox: null })
  // the course page says what the sandbox is once, in the description; there is no separate note
  expect("sandboxNotes" in c).toBe(false)
  expect(c.modules[0].lessons[0]).toMatchObject({ ready: false, sandbox: null })
})

it("rejects reserved ids, bad slugs, bad status and alias collisions", () => {
  const bad = (mods: string, top?: string) => () => compileCourse(yaml(mods, top), "course.yaml", heads(), new Set(), P)
  expect(bad("  - { id: resources, title: R, lessons: [] }\n")).toThrow(/reserved/)
  expect(bad("  - { id: m, title: M, lessons: [{ id: exam, title: E }] }\n")).toThrow(/reserved/)
  expect(bad("  - { id: Bad_Id, title: M, lessons: [] }\n")).toThrow(/lowercase/)
  expect(bad("  - { id: m, title: M, lessons: [] }\n", "status: live")).toThrow(/draft or published/)
  expect(bad("  - { id: m, title: M, lessons: [] }\n", "sandbox: { image: 'docker:dind' }")).toThrow(/unknown key "image"/)
  expect(bad("  - { id: a, title: A, lessons: [] }\n  - { id: a, title: A2, lessons: [] }\n")).toThrow(/module "a" is listed twice/)
  expect(bad("  - { id: a, title: A, lessons: [{ id: x, title: X }, { id: x, title: Y }] }\n")).toThrow(/lesson "x" is listed twice/)
  expect(bad("  - { id: a, title: A, lessons: [] }\n  - { id: b, title: B, aliases: [a], lessons: [] }\n")).toThrow(/alias "a" .* collides/)
  expect(bad("  - { id: a, title: A, aliases: [x], lessons: [] }\n  - { id: b, title: B, aliases: [x], lessons: [] }\n")).toThrow(/alias "x" .* twice/)
  expect(bad("  - { id: a, title: A, lessons: [{ id: l, title: L }, { id: k, title: K, aliases: [a/l] }] }\n")).toThrow(/alias "a\/l" .* collides/)
  expect(bad("  - { id: m, title: M, sandbox: { nodes: 4 }, lessons: [] }\n")).toThrow(/at most 3/)
})

it("names the course's icon, from the set the site can draw", () => {
  const course = (icon: string) => () => compileCourse(yaml("  - { id: m, title: M, lessons: [] }\n", undefined, icon), "course.yaml", heads(), new Set(), P)
  expect(course("icon: rust\n")().icon).toBe("rust")
  expect(course("icon: redis\n")().icon).toBe("redis")
  expect(course("")).toThrow(/icon/)
  expect(course("icon: python\n")).toThrow(
    /icon must be one of c, code, docker, git, kafka, kubernetes, linux, nginx, postgresql, redis, rust, system-design, typescript, not "python"/,
  )
})
