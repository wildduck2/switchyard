/**
 * Questions worth a second look: lesson quiz and command items you missed or
 * needed the answer for, and exam questions you got wrong in your latest attempt.
 * Answering one right on the Review page marks it reviewed, which takes it off
 * the list until you miss it again.
 */
import { gradeCommand, gradeQuiz } from "@switchyard/kit/grading"
import type { CommandItem, Exam, Lesson, QuizItem } from "@switchyard/kit/types"
import type { ExamAttempt, ExamState, ItemState, State } from "./store"

export type Question = QuizItem | CommandItem

export interface ReviewItem {
  source: "lesson" | "exam"
  /** lesson key (course/module/lesson) or exam key (course/module) */
  key: string
  item: Question
  why: string
}

export function answeredRight(q: Question, a: unknown) {
  if (a === undefined) return false
  return q.kind === "quiz" ? gradeQuiz(q, a as number[]) : gradeCommand(q, a as string)
}

/** missed, and not answered right on the Review page since */
function missed(s: ItemState) {
  if (s.skipped || s.self || !s.tries) return false
  if (s.reviewed && s.reviewed >= s.at) return false
  return !s.ok || !!s.assisted || s.tries > 1
}

function whyLesson(s: ItemState) {
  if (!s.ok) return "Not answered right yet"
  if (s.assisted) return "You looked at the answer"
  const wrong = s.tries - 1
  return `Right after ${wrong} wrong ${wrong === 1 ? "try" : "tries"}`
}

/** lesson keys with at least one missed item, so only those lessons get loaded */
export function lessonsToLoad(s: State): string[] {
  return Object.entries(s.lessons)
    .filter(([, l]) => Object.values(l.items).some(missed))
    .map(([key]) => key)
}

/** exam keys with a finished attempt that was not perfect */
export function examsToLoad(s: State): string[] {
  return Object.entries(s.exams)
    .filter(([, e]) => {
      const a = latestFinished(e)
      return !!a && (a.correct ?? 0) < a.questions.length
    })
    .map(([key]) => key)
}

const latestFinished = (e: ExamState): ExamAttempt | undefined => e.attempts.filter((a) => a.finished).at(-1)

export function missedInLesson(key: string, lesson: Lesson, s: State): ReviewItem[] {
  const items = s.lessons[key]?.items ?? {}
  return lesson.blocks.flatMap((b) => {
    if (b.kind !== "quiz" && b.kind !== "command") return []
    const st = items[b.id]
    return st && missed(st) ? [{ source: "lesson" as const, key, item: b, why: whyLesson(st) }] : []
  })
}

export function missedInExam(key: string, exam: Exam, s: State): ReviewItem[] {
  const e = s.exams[key]
  const a = e && latestFinished(e)
  if (!e || !a?.finished) return []
  const finished = a.finished
  const byId = new Map(exam.questions.map((q) => [q.id, q]))
  return a.questions.flatMap((id) => {
    const q = byId.get(id)
    if (!q || answeredRight(q, a.answers[id])) return []
    if ((e.reviewed?.[id] ?? 0) >= finished) return []
    return [{ source: "exam" as const, key, item: q, why: "Missed in your last exam attempt" }]
  })
}
