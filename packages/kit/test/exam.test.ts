import { expect, it } from "bun:test"

import { compileExam } from "../src/compiler"

const exam = (practical: string) =>
  `id: e\ntitle: E\nquestions:\n  - id: q\n    question: Q\n    options: [a, { text: b, correct: true }]\npractical:\n${practical}`
const one = { profile: "docker", nodes: 1 }

it("allows a practical checklist and forbids optional tasks", () => {
  const e = compileExam(exam("  checklist:\n    id: pc\n    title: Do it\n    items: [{ id: a, text: A }]\n"), "e.yaml", { sandbox: null })
  expect(e.practical).toMatchObject({ tasks: [], checklist: { id: "pc" } })
  expect(() =>
    compileExam(exam("  tasks:\n    - { id: t, title: T, goal: G, optional: true, checks: [{ name: c, run: 'true' }] }\n"), "e.yaml", { sandbox: one }),
  ).toThrow(/optional/)
  expect(() => compileExam(exam("  tasks:\n    - { id: t, title: T, goal: G, checks: [{ name: c, run: 'true' }] }\n"), "e.yaml", { sandbox: null })).toThrow(
    /no sandbox/,
  )
  expect(() => compileExam(exam("  intro: nothing\n"), "e.yaml", { sandbox: null })).toThrow(/needs a practical checklist/)
})

it("needs a practical part, so passing always means both parts", () => {
  expect(() => compileExam(exam("  intro: nothing\n"), "e.yaml", { sandbox: one })).toThrow(/needs a practical part/)
  expect(() => compileExam(exam("  intro: nothing\n"), "e.yaml")).toThrow(/needs a practical part/)
})

it("keeps ids unique across questions, tasks and the checklist, and bounds nodes", () => {
  expect(() => compileExam(exam("  checklist: { id: q, title: T, items: [{ id: a, text: A }] }\n"), "e.yaml", { sandbox: null })).toThrow(/duplicate id "q"/)
  expect(() =>
    compileExam(exam("  tasks:\n    - { id: t, title: T, goal: G, node: 2, checks: [{ name: c, run: 'true' }] }\n"), "e.yaml", { sandbox: one }),
  ).toThrow(/uses node 2/)
  expect(compileExam(exam("  tasks:\n    - { id: t, title: T, goal: G, checks: [{ name: c, run: 'true' }] }\n"), "e.yaml").practical.tasks).toHaveLength(1)
})

it("draws no more questions than it has", () => {
  expect(compileExam(`${exam("  checklist: { id: pc, title: T, items: [{ id: a, text: A }] }\n")}draw: 1\n`, "e.yaml").draw).toBe(1)
  expect(() => compileExam(`${exam("  checklist: { id: pc, title: T, items: [{ id: a, text: A }] }\n")}draw: 2\n`, "e.yaml")).toThrow(
    /draw must be a whole number from 0 \(all\) to 1/,
  )
})

it("holds an intro that states the counts to the exam's real numbers", () => {
  const withIntro = (intro: string) => `${exam("  checklist: { id: pc, title: T, items: [{ id: a, text: A }] }\n")}draw: 1\nminutes: 20\nintro: ${intro}\n`
  expect(compileExam(withIntro("Draws 1 question from a pool of 1 and gives you 20 minutes."), "e.yaml").intro).toMatch(/pool of 1/)
  expect(() => compileExam(withIntro("It draws 1 question from a pool of 3."), "e.yaml")).toThrow(/intro says a pool of 3 questions, but the exam has 1/)
  expect(() => compileExam(withIntro("It draws 5 questions."), "e.yaml")).toThrow(/intro says it draws 5, but the exam draws 1/)
  expect(() => compileExam(withIntro("You get 30 minutes."), "e.yaml")).toThrow(/intro says 30 minutes, but the exam has 20/)
})
