import { describe, expect, it } from "bun:test"

import type { Exam, Lesson } from "@switchyard/kit/types"
import { examsToLoad, lessonsToLoad, missedInExam, missedInLesson } from "./review"
import type { ItemState, State } from "./store"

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
  it("ignores an attempt still in progress", () => {
    const open = { ...attempt({}), finished: undefined }
    expect(missedInExam("docker/m1", exam, state({}, { "docker/m1": { attempts: [open], practical: {} } }))).toEqual([])
  })
})
