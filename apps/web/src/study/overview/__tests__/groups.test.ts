import { expect, test } from "bun:test"

import type { Bookmark, Highlight, Note } from "../../store"
import { overviewGroups } from "../groups"

const note = (text: string): Note => ({ json: {}, text, updatedAt: 1 })
const hl = (id: string): Highlight => ({ id, quote: "q", prefix: "", suffix: "", color: "yellow", createdAt: 1 })
const bm = (course: string, module: string, lesson: string): Bookmark => ({
  id: `${course}-${module}-${lesson}`,
  course,
  module,
  lesson,
  anchorId: null,
  label: "b",
  createdAt: 1,
})

test("groups notes, highlights and bookmarks by course then module with counts", () => {
  const groups = overviewGroups({
    notes: { byLesson: { "docker/storage/volumes": note("a"), "docker/storage/bind": note("b"), "git/basics/init": note("c") } },
    highlights: { "docker/storage/volumes": [hl("h1"), hl("h2")] },
    bookmarks: [bm("docker", "storage", "volumes"), bm("git", "basics", "init")],
  })
  expect(groups.map((g) => g.course)).toEqual(["docker", "git"])
  const docker = groups[0]
  expect(docker.counts).toEqual({ notes: 2, highlights: 2, bookmarks: 1 })
  expect(docker.modules).toHaveLength(1)
  expect(docker.modules[0]).toMatchObject({ module: "storage", counts: { notes: 2, highlights: 2, bookmarks: 1 } })
  expect(groups[1].counts).toEqual({ notes: 1, highlights: 0, bookmarks: 1 })
})

test("a module with only an empty highlight list is not listed", () => {
  const groups = overviewGroups({ notes: { byLesson: {} }, highlights: { "docker/storage/volumes": [] }, bookmarks: [] })
  expect(groups).toEqual([])
})

test("modules within a course are sorted by id", () => {
  const groups = overviewGroups({
    notes: { byLesson: { "c/zeta/l": note("z"), "c/alpha/l": note("a") } },
    highlights: {},
    bookmarks: [],
  })
  expect(groups[0].modules.map((m) => m.module)).toEqual(["alpha", "zeta"])
})
