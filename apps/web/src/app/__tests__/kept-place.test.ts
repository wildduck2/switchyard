import { describe, expect, it } from "bun:test"

import { memoryStore } from "@/lib/__tests__/memory-store"
import { placeFor, questionFor, savePlace, saveQuestion } from "../kept-place"

const LESSON = JSON.stringify({ page: "lesson", course: "rust", module: "ownership", lesson: "borrowing" })
const OTHER = JSON.stringify({ page: "lesson", course: "rust", module: "ownership", lesson: "slices" })

describe("the place a page was scrolled to", () => {
  it("is where a reload of the same page goes back to", () => {
    const s = memoryStore()
    savePlace(LESSON, 1834.6, s)
    expect(placeFor(LESSON, s)).toBe(1835)
  })

  it("is kept for the last page alone: another page opens at its top", () => {
    const s = memoryStore()
    savePlace(LESSON, 1834, s)
    savePlace(OTHER, 400, s)
    expect(placeFor(LESSON, s)).toBeNull()
    expect(placeFor(OTHER, s)).toBe(400)
  })

  it("is nothing at the top of the page, or when what was kept does not read as a place", () => {
    const s = memoryStore()
    savePlace(LESSON, 0, s)
    expect(placeFor(LESSON, s)).toBeNull()
    for (const bad of ["{oops", "null", JSON.stringify({ route: LESSON, top: "9" }), JSON.stringify({ route: LESSON, top: -5 })]) {
      s.map.set("switchyard.place", bad)
      expect(placeFor(LESSON, s)).toBeNull()
    }
  })
})

describe("the question an exam attempt is on", () => {
  it("is where a reload of the attempt goes back to", () => {
    const s = memoryStore()
    expect(questionFor("a1", 10, s)).toBe(0)
    saveQuestion("a1", 6, s)
    expect(questionFor("a1", 10, s)).toBe(6)
  })

  it("is the first question in another attempt", () => {
    const s = memoryStore()
    saveQuestion("a1", 6, s)
    expect(questionFor("a2", 10, s)).toBe(0)
  })

  it("is a question the attempt has, whatever was kept", () => {
    const s = memoryStore()
    saveQuestion("a1", 12, s)
    expect(questionFor("a1", 10, s)).toBe(9)
    for (const bad of ["{oops", JSON.stringify({ attempt: "a1", i: -1 }), JSON.stringify({ attempt: "a1", i: 2.5 })]) {
      s.map.set("switchyard.exam.question", bad)
      expect(questionFor("a1", 10, s)).toBe(0)
    }
  })
})
