import { beforeEach, expect, test } from "bun:test"

import { progress } from "./store"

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
