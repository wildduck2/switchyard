import { expect, test } from "bun:test"

import type { Route } from "@/app/router"
import { studyContext } from "../context"

test("a lesson route yields a lesson context carrying the lessonKey", () => {
  expect(studyContext({ page: "lesson", course: "docker", module: "storage", lesson: "volumes" })).toEqual({
    mode: "lesson",
    course: "docker",
    module: "storage",
    lesson: "volumes",
    lessonKey: "docker/storage/volumes",
  })
})

test("a module route scopes to its module", () => {
  expect(studyContext({ page: "module", course: "docker", module: "storage" })).toEqual({ mode: "scope", course: "docker", module: "storage" })
})

test("an exam route scopes to its module", () => {
  expect(studyContext({ page: "exam", course: "docker", module: "storage" })).toEqual({ mode: "scope", course: "docker", module: "storage" })
})

test("a course route scopes to the course with no module", () => {
  expect(studyContext({ page: "course", course: "docker" })).toEqual({ mode: "scope", course: "docker" })
})

test("a resources route scopes to the course", () => {
  expect(studyContext({ page: "resources", course: "docker" })).toEqual({ mode: "scope", course: "docker" })
})

test("pages outside any course are overview", () => {
  const pages: Route[] = [{ page: "catalog" }, { page: "sandbox" }, { page: "progress" }, { page: "review" }, { page: "notfound" }]
  for (const r of pages) expect(studyContext(r)).toEqual({ mode: "overview" })
})
