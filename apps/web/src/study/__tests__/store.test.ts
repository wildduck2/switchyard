import { beforeEach, expect, test } from "bun:test"

import { buildAliasMap } from "@switchyard/kit/aliases"
import { emptyStudy, loadStudy, study } from "../store"

const map = buildAliasMap([{ id: "docker", modules: [{ id: "storage", aliases: ["m06"], lessons: [{ id: "volumes", aliases: [] }] }] }] as never)

beforeEach(() => study.clear())

test("junk, nothing, and a wrong version load as an empty study", () => {
  expect(loadStudy("{nope", map)).toEqual(emptyStudy())
  expect(loadStudy(null, map)).toEqual(emptyStudy())
  expect(loadStudy(JSON.stringify({ v: 9 }), map)).toEqual(emptyStudy())
})

test("a note under an old module id moves to the new id on load", () => {
  const s = loadStudy(
    JSON.stringify({ ...emptyStudy(), notes: { global: null, byLesson: { "docker/m06/volumes": { json: {}, text: "hi", updatedAt: 1 } } } }),
    map,
  )
  expect(Object.keys(s.notes.byLesson)).toEqual(["docker/storage/volumes"])
})

test("an old-id note does not overwrite a note already saved under the new id", () => {
  const s = loadStudy(
    JSON.stringify({
      ...emptyStudy(),
      notes: {
        global: null,
        byLesson: { "docker/m06/volumes": { json: {}, text: "old", updatedAt: 1 }, "docker/storage/volumes": { json: {}, text: "new", updatedAt: 2 } },
      },
    }),
    map,
  )
  expect(s.notes.byLesson["docker/storage/volumes"].text).toBe("new")
})

test("setNote stores json, text and a timestamp; deleteNote removes it", () => {
  study.setNote("c/m/l", { type: "doc" }, "hello")
  expect(study.get().notes.byLesson["c/m/l"]).toMatchObject({ text: "hello" })
  expect(study.get().notes.byLesson["c/m/l"].updatedAt).toBeNumber()
  study.deleteNote("c/m/l")
  expect(study.get().notes.byLesson["c/m/l"]).toBeUndefined()
})

test("the global note round-trips", () => {
  study.setGlobalNote({ type: "doc" }, "g")
  expect(study.get().notes.global).toMatchObject({ text: "g" })
})

test("addBookmark stores a bookmark with an id and timestamp; deleteBookmark removes it", () => {
  const id = study.addBookmark({ course: "c", module: "m", lesson: "l", anchorId: "intro", label: "Intro" })
  const b = study.get().bookmarks[0]
  expect(b).toMatchObject({ id, course: "c", module: "m", lesson: "l", anchorId: "intro", label: "Intro" })
  expect(b.createdAt).toBeNumber()
  study.deleteBookmark(id)
  expect(study.get().bookmarks).toHaveLength(0)
})

test("setBookmarkLabel renames a bookmark", () => {
  const id = study.addBookmark({ course: "c", module: "m", lesson: "l", anchorId: null, label: "old" })
  study.setBookmarkLabel(id, "new")
  expect(study.get().bookmarks.find((b) => b.id === id)?.label).toBe("new")
})

test("a bookmark under an old module id moves to the new id on load", () => {
  const s = loadStudy(
    JSON.stringify({
      ...emptyStudy(),
      bookmarks: [{ id: "x", course: "docker", module: "m06", lesson: "volumes", anchorId: null, label: "v", createdAt: 1 }],
    }),
    map,
  )
  expect(s.bookmarks[0]).toMatchObject({ module: "storage", lesson: "volumes" })
})

test("addHighlight stores a highlight with an id and timestamp; deleteHighlight removes it and drops the empty lesson key", () => {
  const id = study.addHighlight("c/m/l", { quote: "fox", prefix: "the ", suffix: " jumps", color: "yellow" })
  const h = study.get().highlights["c/m/l"][0]
  expect(h).toMatchObject({ id, quote: "fox", color: "yellow" })
  expect(h.createdAt).toBeNumber()
  study.deleteHighlight("c/m/l", id)
  expect(study.get().highlights["c/m/l"]).toBeUndefined()
})

test("highlights under an old module id move to the new id on load", () => {
  const s = loadStudy(
    JSON.stringify({
      ...emptyStudy(),
      highlights: { "docker/m06/volumes": [{ id: "h", quote: "q", prefix: "", suffix: "", color: "green", createdAt: 1 }] },
    }),
    map,
  )
  expect(Object.keys(s.highlights)).toEqual(["docker/storage/volumes"])
})

test("ui position and collapsed persist in the store", () => {
  study.setPos({ right: 10, bottom: 20 })
  study.setCollapsed(true)
  expect(study.get().ui).toMatchObject({ pos: { right: 10, bottom: 20 }, collapsed: true })
})

test("the active tab persists in the store", () => {
  expect(study.get().ui.lastTab).toBeUndefined()
  study.setTab("bookmarks")
  expect(study.get().ui.lastTab).toBe("bookmarks")
})

test("export and import round-trip the whole study store", () => {
  study.setNote("c/m/l", { type: "doc" }, "note")
  const id = study.addBookmark({ course: "c", module: "m", lesson: "l", anchorId: null, label: "b" })
  study.addHighlight("c/m/l", { quote: "q", prefix: "", suffix: "", color: "pink" })
  const dump = study.export()
  study.clear()
  expect(study.get().bookmarks).toHaveLength(0)
  study.import(dump)
  expect(study.get().notes.byLesson["c/m/l"]).toMatchObject({ text: "note" })
  expect(study.get().bookmarks.find((b) => b.id === id)?.label).toBe("b")
  expect(study.get().highlights["c/m/l"][0].quote).toBe("q")
})

test("importing study data keeps this browser's popup ui and does not carry ui in the export", () => {
  study.setPos({ right: 99, bottom: 88 })
  study.setTab("bookmarks")
  const dump = JSON.stringify({
    v: 1,
    notes: { global: null, byLesson: { "a/b/c": { json: {}, text: "x", updatedAt: 1 } } },
    bookmarks: [],
    highlights: {},
    ui: { pos: { right: 1, bottom: 1 }, collapsed: true, lastTab: "highlights" },
  })
  study.import(dump)
  expect(study.get().notes.byLesson["a/b/c"]).toMatchObject({ text: "x" })
  expect(study.get().ui).toMatchObject({ pos: { right: 99, bottom: 88 }, lastTab: "bookmarks" })
  expect(JSON.parse(study.export()).ui).toBeUndefined()
})

test("importing a non-study file throws instead of wiping the store", () => {
  study.setNote("c/m/l", { type: "doc" }, "keep")
  expect(() => study.import(JSON.stringify({ v: 9, not: "study" }))).toThrow()
  expect(study.get().notes.byLesson["c/m/l"]).toMatchObject({ text: "keep" })
})

test("setHighlightNote attaches a note to a highlight, and an empty note clears it", () => {
  const id = study.addHighlight("c/m/l", { quote: "fox", prefix: "", suffix: "", color: "yellow" })
  study.setHighlightNote("c/m/l", id, "worth remembering")
  expect(study.get().highlights["c/m/l"][0].note).toBe("worth remembering")
  study.setHighlightNote("c/m/l", id, "   ")
  expect(study.get().highlights["c/m/l"][0].note).toBeUndefined()
})

test("setHighlightColor recolors a highlight in place", () => {
  const id = study.addHighlight("c/m/l", { quote: "fox", prefix: "", suffix: "", color: "yellow" })
  study.setHighlightColor("c/m/l", id, "green")
  expect(study.get().highlights["c/m/l"][0].color).toBe("green")
})

test("a highlight note round-trips through export and import", () => {
  const id = study.addHighlight("c/m/l", { quote: "fox", prefix: "", suffix: "", color: "yellow" })
  study.setHighlightNote("c/m/l", id, "keep me")
  const dump = study.export()
  study.clear()
  study.import(dump)
  expect(study.get().highlights["c/m/l"][0].note).toBe("keep me")
})

test("ui size persists in the store but stays out of the export", () => {
  study.setSize({ w: 420, h: 380 })
  expect(study.get().ui.size).toEqual({ w: 420, h: 380 })
  expect(JSON.parse(study.export()).ui).toBeUndefined()
})

test("a write survives a throwing storage", () => {
  const g: { localStorage?: Storage } = globalThis as never
  const orig = g.localStorage
  g.localStorage = {
    length: 0,
    clear() {},
    getItem: () => null,
    key: () => null,
    removeItem() {},
    setItem() {
      throw new Error("full")
    },
  }
  try {
    expect(() => study.setNote("c/m/l", { type: "doc" }, "x")).not.toThrow()
  } finally {
    g.localStorage = orig
  }
  expect(study.get().notes.byLesson["c/m/l"]).toMatchObject({ text: "x" })
})
