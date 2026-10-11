import { describe, expect, test } from "bun:test"

import type { Course } from "@switchyard/kit/types"
import { examLocked, frontier, lessonLocked, lessonsLeftInModule, nextOpenLesson } from "../gating"
import type { State } from "../store"

/** a course of two modules: two ready lessons, then two ready and one still being written */
const course = {
  id: "c",
  modules: [
    {
      id: "m1",
      lessons: [
        { id: "a", ready: true },
        { id: "b", ready: true },
      ],
    },
    {
      id: "m2",
      lessons: [
        { id: "c", ready: true },
        { id: "d", ready: true },
        { id: "e", ready: false },
      ],
    },
  ],
} as unknown as Course

const done = (...keys: string[]): State =>
  ({
    v: 1,
    exams: {},
    lessons: Object.fromEntries(keys.map((k) => [k, { items: {}, completed: 1 }])),
  }) as unknown as State

describe("frontier", () => {
  test("a fresh course opens at its first lesson", () => {
    expect(frontier(course, done())).toBe(0)
  })

  test("it advances one lesson at a time", () => {
    expect(frontier(course, done("c/m1/a"))).toBe(1)
    expect(frontier(course, done("c/m1/a", "c/m1/b"))).toBe(2)
  })

  test("it crosses a module boundary without stopping", () => {
    // the third ready lesson is the first of module 2, so finishing module 1 opens it
    expect(nextOpenLesson(course, done("c/m1/a", "c/m1/b"))?.lesson.id).toBe("c")
  })

  test("a finished course stays on its last lesson rather than running off the end", () => {
    const all = done("c/m1/a", "c/m1/b", "c/m2/c", "c/m2/d")
    expect(frontier(course, all)).toBe(3)
    expect(nextOpenLesson(course, all)?.lesson.id).toBe("d")
  })
})

describe("the cached frontier", () => {
  test("a new state is a new answer, since progress is replaced and never edited", () => {
    // the frontier is memoised on the state object; two states must not share one answer
    const before = done("c/m1/a")
    const after = done("c/m1/a", "c/m1/b")
    expect(frontier(course, before)).toBe(1)
    expect(frontier(course, after)).toBe(2)
    // asking again in the other order gets the same two answers, not whichever was computed last
    expect(frontier(course, before)).toBe(1)
    expect(frontier(course, after)).toBe(2)
  })

  test("the same state asked twice agrees with itself", () => {
    const s = done("c/m1/a")
    expect(frontier(course, s)).toBe(frontier(course, s))
    expect(lessonLocked(course, "m1", "b", s)).toBe(false)
    expect(lessonLocked(course, "m2", "c", s)).toBe(true)
  })
})

describe("lessonLocked", () => {
  test("the first lesson is never locked", () => {
    expect(lessonLocked(course, "m1", "a", done())).toBe(false)
  })

  test("a later lesson is locked until the one before it is finished", () => {
    expect(lessonLocked(course, "m1", "b", done())).toBe(true)
    expect(lessonLocked(course, "m1", "b", done("c/m1/a"))).toBe(false)
  })

  test("finishing out of order does not open the skipped one's successor", () => {
    // completing lesson b without a leaves the frontier at a, so c stays shut
    expect(lessonLocked(course, "m2", "c", done("c/m1/b"))).toBe(true)
  })

  test("a finished lesson stays open, so it can be re-read", () => {
    const all = done("c/m1/a", "c/m1/b", "c/m2/c", "c/m2/d")
    expect(lessonLocked(course, "m1", "a", all)).toBe(false)
  })

  test("a lesson finished out of order is not taken back", () => {
    // progress saved before lessons opened in order can hold any set; b is finished and a is not,
    // and b must stay open even though the lesson before it is still outstanding
    expect(lessonLocked(course, "m1", "b", done("c/m1/b"))).toBe(false)
    // its successor is still shut, which is the frontier's job, not this exception's
    expect(lessonLocked(course, "m2", "c", done("c/m1/b"))).toBe(true)
  })

  test("a lesson that is not ready is not part of the sequence", () => {
    // it is shown as "soon" rather than locked, and must not be reported as locked on top of that
    expect(lessonLocked(course, "m2", "e", done())).toBe(false)
  })
})

describe("examLocked", () => {
  test("an exam is shut while any ready lesson of its module is unfinished", () => {
    expect(examLocked(course, course.modules[0], done())).toBe(true)
    expect(examLocked(course, course.modules[0], done("c/m1/a"))).toBe(true)
  })

  test("it opens when they are all finished", () => {
    expect(examLocked(course, course.modules[0], done("c/m1/a", "c/m1/b"))).toBe(false)
  })

  test("a lesson still being written does not hold its module's exam shut", () => {
    // module 2's "e" is not ready, so the exam must not wait for something nobody can do
    expect(examLocked(course, course.modules[1], done("c/m2/c", "c/m2/d"))).toBe(false)
  })

  test("the count matches what the exam is waiting for", () => {
    expect(lessonsLeftInModule(course, course.modules[1], done())).toBe(2)
    expect(lessonsLeftInModule(course, course.modules[1], done("c/m2/c"))).toBe(1)
  })

  test("an earlier module's exam does not wait on a later module", () => {
    expect(examLocked(course, course.modules[0], done("c/m1/a", "c/m1/b"))).toBe(false)
  })
})
