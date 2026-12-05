import { expect, test } from "bun:test"

import { progress } from "@/progress/store"
import { study } from "@/study/store"
import { importBackup, makeBackup, splitBackup } from "../backup"

test("makeBackup bundles progress and study; splitBackup recovers both", () => {
  const p = JSON.stringify({ v: 1, lessons: { a: 1 } })
  const s = JSON.stringify({ v: 1, notes: { global: null, byLesson: {} }, bookmarks: [], highlights: {} })
  const bundle = makeBackup(p, s)
  expect(JSON.parse(bundle).kind).toBe("switchyard-backup")

  const parts = splitBackup(bundle)
  expect(JSON.parse(parts.progress ?? "null")).toEqual({ v: 1, lessons: { a: 1 } })
  expect(JSON.parse(parts.study ?? "null")).toEqual({ v: 1, notes: { global: null, byLesson: {} }, bookmarks: [], highlights: {} })
})

test("splitBackup treats a legacy progress-only file as progress, no study", () => {
  const legacy = JSON.stringify({ v: 1, lessons: {}, exams: {}, enrolled: {} })
  const parts = splitBackup(legacy)
  expect(parts.progress).toBe(legacy)
  expect(parts.study).toBeNull()
})

test("splitBackup tolerates a bundle that carries only one half", () => {
  const parts = splitBackup(JSON.stringify({ kind: "switchyard-backup", v: 1, progress: { v: 1 } }))
  expect(parts.progress).not.toBeNull()
  expect(parts.study).toBeNull()
})

test("splitBackup rejects a half from a different version before anyone commits", () => {
  expect(() => splitBackup(JSON.stringify({ kind: "switchyard-backup", v: 1, progress: { v: 1 }, study: { v: 9 } }))).toThrow()
  expect(() => splitBackup("{not json")).toThrow()
})

test("importBackup is atomic: a bad study half leaves progress untouched", () => {
  progress.clear()
  study.clear()
  progress.import(JSON.stringify({ v: 1, enrolled: { docker: 1 } }))
  study.setNote("c/m/l", { type: "doc" }, "keep")
  const progressBefore = progress.export()

  const bundle = JSON.stringify({ kind: "switchyard-backup", v: 1, progress: { v: 1, enrolled: { git: 2 } }, study: { v: 9 } })
  expect(() => importBackup(bundle)).toThrow()

  // progress was never overwritten, study note is intact
  expect(progress.export()).toBe(progressBefore)
  expect(study.get().notes.byLesson["c/m/l"]).toMatchObject({ text: "keep" })
})
