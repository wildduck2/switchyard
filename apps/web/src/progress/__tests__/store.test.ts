import { beforeEach, expect, test } from "bun:test"

import { buildAliasMap } from "@switchyard/kit/aliases"
import { loadState, progress } from "../store"

beforeEach(() => progress.clear())

test("a passed item stays passed after a failed try", () => {
  progress.record("c/m/l", "t", { ok: true })
  progress.record("c/m/l", "t", { ok: false })
  expect(progress.get().lessons["c/m/l"].items.t).toMatchObject({ ok: true, tries: 2 })
})

test("a self-checked item can be unticked, and ticking is not a try", () => {
  progress.record("c/m/l", "list", { ok: true, self: true })
  progress.record("c/m/l", "list", { ok: false, self: true })
  expect(progress.get().lessons["c/m/l"].items.list).toMatchObject({ ok: false, tries: 0, self: true })
})

test("a lesson completes when every required item is passed or skipped", () => {
  progress.record("c/m/l", "a", { ok: true })
  progress.settle("c/m/l", ["a", "b"])
  expect(progress.get().lessons["c/m/l"].completed).toBeUndefined()
  progress.record("c/m/l", "b", { ok: false, skipped: true })
  progress.settle("c/m/l", ["a", "b"])
  expect(progress.get().lessons["c/m/l"].completed).toBeNumber()
})

test("the practical passes once its tasks and its checklist are done", () => {
  const required = ["p-task", "p-list"]
  progress.recordPractical("c/m", "p-task", { ok: true }, required)
  expect(progress.get().exams["c/m"].practicalPassedAt).toBeUndefined()
  progress.recordPractical("c/m", "p-list", { ok: true, self: true }, required)
  expect(progress.get().exams["c/m"].practicalPassedAt).toBeNumber()
})

const map = buildAliasMap([{ id: "docker", modules: [{ id: "storage", aliases: ["m06"], lessons: [{ id: "volumes", aliases: [] }] }] }] as never)

test("a v1 store migrates on load", () => {
  const s = loadState(
    JSON.stringify({
      v: 1,
      lessons: { "docker/m06/volumes": { started: 1, items: {} } },
      exams: { "docker/m06": { attempts: [], practical: {} } },
      last: "docker/m06/volumes",
    }),
    map,
  )
  expect(Object.keys(s.lessons)).toEqual(["docker/storage/volumes"])
  expect(Object.keys(s.exams)).toEqual(["docker/storage"])
  expect(s.last).toBe("docker/storage/volumes")
})

test("junk and nothing load as an empty store", () => {
  expect(loadState("{nope", map)).toEqual({ v: 1, lessons: {}, exams: {}, enrolled: {} })
  expect(loadState(null, map)).toEqual({ v: 1, lessons: {}, exams: {}, enrolled: {} })
  expect(loadState(JSON.stringify({ v: 9 }), map)).toEqual({ v: 1, lessons: {}, exams: {}, enrolled: {} })
})

test("a save from before enrolment counts the courses you have progress in", () => {
  const s = loadState(
    JSON.stringify({
      v: 1,
      lessons: { "docker/m06/volumes": { started: 1, items: {} } },
      exams: { "rust/basics": { attempts: [], practical: {} } },
    }),
    map,
  )
  expect(Object.keys(s.enrolled).sort()).toEqual(["docker", "rust"])
})

test("a course you left stays left when the store loads again", () => {
  const s = loadState(JSON.stringify({ v: 1, lessons: { "docker/m06/volumes": { started: 1, items: {} } }, exams: {}, enrolled: {} }), map)
  expect(s.enrolled).toEqual({})
})

test("visiting a lesson enrolls you in its course", () => {
  progress.visit("rust/ownership/moves")
  expect(progress.get().enrolled.rust).toBeNumber()
})

test("leaving a course keeps the lessons you did", () => {
  progress.enroll("docker")
  progress.record("docker/m/l", "t", { ok: true })
  progress.unenroll("docker")
  expect(progress.get().enrolled.docker).toBeUndefined()
  expect(progress.get().lessons["docker/m/l"]).toBeDefined()
})
