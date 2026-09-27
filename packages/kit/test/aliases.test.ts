import { describe, expect, it } from "bun:test"
import { buildAliasMap, migrateProgress, resolveLesson, resolveModule } from "../src/aliases"

const courses = [
  {
    id: "docker",
    modules: [
      {
        id: "containers-from-zero",
        aliases: ["m01"],
        lessons: [
          { id: "what-is-a-container", aliases: [] },
          { id: "moved-in", aliases: ["m04/old-name"] },
        ],
      },
      { id: "storage", aliases: ["m06"], lessons: [{ id: "volumes", aliases: ["named-volumes"] }] },
    ],
  },
] as never
const map = buildAliasMap(courses)

describe("buildAliasMap", () => {
  it("maps modules, lessons under a module alias, and explicit lesson aliases", () => {
    expect(map.modules.get("docker/m01")).toBe("docker/containers-from-zero")
    expect(map.lessons.get("docker/m01/what-is-a-container")).toBe("docker/containers-from-zero/what-is-a-container")
    expect(map.lessons.get("docker/m04/old-name")).toBe("docker/containers-from-zero/moved-in")
    expect(map.lessons.get("docker/storage/named-volumes")).toBe("docker/storage/volumes")
    expect(map.lessons.get("docker/m06/named-volumes")).toBe("docker/storage/volumes")
  })
})

describe("migrateProgress", () => {
  const v1: { v: number; lessons: Record<string, unknown>; exams: Record<string, unknown>; last: string } = {
    v: 1,
    lessons: { "docker/m01/what-is-a-container": { started: 1, items: { q: { ok: true } } }, "docker/m06/volumes": { started: 2, items: {} } },
    exams: { "docker/m01": { attempts: [], practical: {} } },
    last: "docker/m06/volumes",
  }
  it("moves every old key and last", () => {
    const s = migrateProgress(v1, map)
    expect(Object.keys(s.lessons).sort()).toEqual(["docker/containers-from-zero/what-is-a-container", "docker/storage/volumes"])
    expect(Object.keys(s.exams)).toEqual(["docker/containers-from-zero"])
    expect(s.last).toBe("docker/storage/volumes")
    expect(s.lessons["docker/containers-from-zero/what-is-a-container"]).toBe(v1.lessons["docker/m01/what-is-a-container"])
  })
  it("is idempotent and returns the same object when nothing moves", () => {
    const once = migrateProgress(v1, map)
    expect(migrateProgress(once, map)).toBe(once)
  })
  it("never overwrites a target and never deletes", () => {
    const both: typeof v1 = { ...v1, lessons: { ...v1.lessons, "docker/containers-from-zero/what-is-a-container": { started: 9, items: {} } } }
    const s = migrateProgress(both, map)
    expect(s.lessons["docker/containers-from-zero/what-is-a-container"]).toEqual({ started: 9, items: {} })
    expect(s.lessons["docker/m01/what-is-a-container"]).toBeDefined()
  })
  it("does not touch the input", () => {
    const copy = structuredClone(v1)
    migrateProgress(v1, map)
    expect(v1).toEqual(copy)
  })
})

describe("route resolution", () => {
  it("resolves old module and lesson ids", () => {
    expect(resolveModule(map, "docker", "m01")).toBe("containers-from-zero")
    expect(resolveModule(map, "docker", "nope")).toBeNull()
    expect(resolveLesson(map, "docker", "m04", "old-name")).toEqual({ module: "containers-from-zero", lesson: "moved-in" })
    expect(resolveLesson(map, "docker", "m01", "nope")).toBeNull()
  })
})
