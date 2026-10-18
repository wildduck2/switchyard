import { describe, expect, it } from "bun:test"

import type { Exam, Lesson } from "@switchyard/kit/types"
import { examsToLoad, finishAttempt, lessonsToLoad, missedInExam, missedInLesson } from "../review"
import type { ExamAttempt, ItemState, State } from "../store"

const quiz = (id: string) => ({
  kind: "quiz",
  id,
  question: id,
  options: [
    { text: "yes", correct: true },
    { text: "no", correct: false },
  ],
})
const command = (id: string) => ({ kind: "command", id, question: id, accept: ["docker ps"] })
const lesson = { blocks: [quiz("q1"), quiz("q2"), command("c1"), { kind: "task", id: "t1" }, quiz("q3"), quiz("q4")] } as unknown as Lesson
const item = (p: Partial<ItemState>): ItemState => ({ ok: true, tries: 1, at: 100, ...p })

const state = (items: Record<string, ItemState>, exams: State["exams"] = {}): State => ({
  v: 1,
  lessons: { "docker/m1/l1": { started: 1, items } },
  exams,
  enrolled: { docker: 1 },
})

describe("lesson items", () => {
  const s = state({
    q1: item({}), // right the first time
    q2: item({ tries: 3 }), // right after two misses
    c1: item({ ok: false, tries: 1 }), // still wrong
    t1: item({ tries: 4 }), // tasks are not questions
    q3: item({ assisted: true }), // looked at the answer
    q4: item({ tries: 2, reviewed: 150 }), // reviewed since
  })
  it("picks missed quiz and command items only, with the reason", () => {
    const got = missedInLesson("docker/m1/l1", lesson, s).map((r) => [r.item.id, r.why])
    expect(got).toEqual([
      ["q2", "Right after 2 wrong tries"],
      ["c1", "Not answered right yet"],
      ["q3", "You looked at the answer"],
    ])
  })
  it("loads only lessons that have something to review", () => {
    expect(lessonsToLoad(s)).toEqual(["docker/m1/l1"])
    expect(lessonsToLoad(state({ q1: item({}) }))).toEqual([])
  })
  it("leaves out a course you are not enrolled in", () => {
    expect(lessonsToLoad({ ...s, enrolled: {} })).toEqual([])
  })
  it("brings an item back when it is missed again after review", () => {
    const again = state({ q4: item({ tries: 3, reviewed: 150, at: 200 }) })
    expect(missedInLesson("docker/m1/l1", lesson, again).map((r) => r.item.id)).toEqual(["q4"])
  })
})

describe("exam questions", () => {
  const exam = { questions: [quiz("e1"), quiz("e2"), command("e3")] } as unknown as Exam
  const attempt = (answers: Record<string, number[] | string>, finished = 500) => ({
    id: String(finished),
    started: 1,
    deadline: 2,
    finished,
    questions: ["e1", "e2", "e3"],
    orders: {},
    answers,
    correct: Object.keys(answers).length,
  })
  it("lists what the latest finished attempt got wrong", () => {
    const s = state({}, { "docker/m1": { attempts: [attempt({ e1: [0], e2: [1], e3: "docker ls" })], practical: {} } })
    expect(missedInExam("docker/m1", exam, s).map((r) => r.item.id)).toEqual(["e2", "e3"])
  })
  it("skips questions reviewed after that attempt, and perfect attempts entirely", () => {
    const s = state({}, { "docker/m1": { attempts: [attempt({ e1: [0], e2: [1] })], practical: {}, reviewed: { e2: 600 } } })
    expect(missedInExam("docker/m1", exam, s).map((r) => r.item.id)).toEqual(["e3"])
    const perfect = state({}, { "docker/m1": { attempts: [{ ...attempt({}), correct: 3 }], practical: {} } })
    expect(examsToLoad(perfect)).toEqual([])
  })
  it("leaves out a course you are not enrolled in", () => {
    const s = state({}, { "docker/m1": { attempts: [attempt({ e1: [0] })], practical: {} } })
    expect(examsToLoad(s)).toEqual(["docker/m1"])
    expect(examsToLoad({ ...s, enrolled: {} })).toEqual([])
  })
  it("ignores an attempt still in progress", () => {
    const open = { ...attempt({}), finished: undefined }
    expect(missedInExam("docker/m1", exam, state({}, { "docker/m1": { attempts: [open], practical: {} } }))).toEqual([])
  })
})

describe("finishAttempt", () => {
  const exam = { passPercent: 70, questions: [quiz("q1"), quiz("q2"), quiz("q3")] } as unknown as Exam
  const attempt = (questions: string[], answers: Record<string, number[]>) =>
    ({ id: "a", started: 0, deadline: 0, questions, orders: {}, answers }) as unknown as ExamAttempt

  it("scores the answers and settles the pass mark", () => {
    const r = finishAttempt(exam, attempt(["q1", "q2", "q3"], { q1: [0], q2: [0], q3: [0] }))
    expect(r.correct).toBe(3)
    expect(r.score).toBe(100)
    expect(r.passed).toBe(true)
  })

  it("a score on the pass mark passes", () => {
    const r = finishAttempt({ ...exam, passPercent: 100 } as Exam, attempt(["q1"], { q1: [0] }))
    expect(r.passed).toBe(true)
  })

  it("an unanswered question is wrong, not skipped", () => {
    const r = finishAttempt(exam, attempt(["q1", "q2", "q3"], { q1: [0] }))
    expect(r.correct).toBe(1)
    expect(Math.round(r.score ?? 0)).toBe(33)
    expect(r.passed).toBe(false)
  })

  it("drops a question the exam no longer has, so the fraction and the percentage agree", () => {
    // "gone" was drawn by an attempt saved before the course was rebuilt without it
    const r = finishAttempt(exam, attempt(["q1", "q2", "gone"], { q1: [0], q2: [0] }))
    expect(r.questions).toEqual(["q1", "q2"])
    expect(r.correct).toBe(2)
    expect(r.score).toBe(100)
  })

  it("an attempt with nothing left to grade scores zero rather than dividing by it", () => {
    const r = finishAttempt(exam, attempt(["gone"], {}))
    expect(r.questions).toEqual([])
    expect(r.correct).toBe(0)
    expect(r.score).toBe(0)
    expect(r.passed).toBe(false)
  })

  it("it marks the attempt finished", () => {
    expect(finishAttempt(exam, attempt(["q1"], { q1: [0] })).finished).toBeGreaterThan(0)
  })
})
