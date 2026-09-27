import type { Exam } from "../types"
import { ContentError } from "./errors"
import { compileCommand, compileQuiz, compileTask } from "./items"
import { list, type Obj, str, yamlAt } from "./yaml"

export function compileExam(src: string, file: string): Exam {
  const o = yamlAt(src, file, 1)
  const questions = list(o, "questions").map((q, i) => {
    const qo = q as Obj
    const kind = qo.kind ?? (qo.accept || qo.pattern ? "command" : "quiz")
    if (kind === "command") return compileCommand(qo, file, null)
    if (kind === "quiz") return compileQuiz(qo, file, null)
    throw new ContentError(file, null, `question ${i + 1}: unknown kind "${String(kind)}"`)
  })
  if (!questions.length) throw new ContentError(file, null, "exam needs questions")
  const p = (o.practical ?? {}) as Obj
  const tasks = list(p, "tasks").map((t) => compileTask(t as Obj, file, null))
  const ids = new Set<string>()
  for (const x of [...questions, ...tasks]) {
    if (ids.has(x.id)) throw new ContentError(file, null, `duplicate id "${x.id}"`)
    ids.add(x.id)
  }
  return {
    id: str(o, "id", file, null),
    title: str(o, "title", file, null),
    intro: str(o, "intro", file, null, false),
    passPercent: Number(o.passPercent ?? 80),
    minutes: Number(o.minutes ?? 30),
    draw: Number(o.draw ?? 0),
    questions,
    practical: { intro: str(p, "intro", file, null, false), setup: str(p, "setup", file, null, false) || undefined, tasks },
  }
}
