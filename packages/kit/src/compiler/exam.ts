import type { SandboxReq } from "../protocol"
import type { Exam } from "../types"
import { ContentError } from "./errors"
import { compileChecklist, compileCommand, compileQuiz, compileTask } from "./items"
import { examProse, noEmDash } from "./prose"
import { boundItem } from "./sandbox"
import { list, type Obj, str, yamlAt } from "./yaml"

/**
 * `opts.sandbox` is the module's effective sandbox. undefined skips the sandbox checks;
 * null means the practical part has to be a checklist.
 */
export function compileExam(src: string, file: string, opts: { sandbox?: SandboxReq | null } = {}): Exam {
  const o = yamlAt(src, file, 1)
  const questions = list(o, "questions").map((q, i) => {
    const qo = q as Obj
    const kind = qo.kind ?? (qo.accept || qo.pattern ? "command" : "quiz")
    if (kind === "command") return compileCommand(qo, file, null)
    if (kind === "quiz") return compileQuiz(qo, file, null)
    throw new ContentError(file, null, `question ${i + 1}: unknown kind "${String(kind)}"`)
  })
  if (!questions.length) throw new ContentError(file, null, "exam needs questions")
  const draw = o.draw ?? 0
  if (typeof draw !== "number" || !Number.isInteger(draw) || draw < 0 || draw > questions.length) {
    throw new ContentError(file, null, `draw must be a whole number from 0 (all) to ${questions.length}, the number of questions`)
  }
  const p = (o.practical ?? {}) as Obj
  const tasks = list(p, "tasks").map((t) => compileTask(t as Obj, file, null))
  const checklist = p.checklist === undefined ? undefined : compileChecklist(p.checklist as Obj, file, null)
  for (const t of tasks) if (t.optional) throw new ContentError(file, null, `exams cannot contain optional tasks ("${t.id}")`)
  if (opts.sandbox === null) {
    if (tasks.length) throw new ContentError(file, null, "this module has no sandbox, so the exam practical cannot have tasks")
    if (!checklist) throw new ContentError(file, null, "this module has no sandbox, so the exam needs a practical checklist")
  } else if (opts.sandbox) {
    for (const t of tasks) boundItem(t, opts.sandbox, "module", file, null)
  }
  // the app marks an exam passed when both parts are, so an empty practical would never pass
  if (!tasks.length && !checklist) throw new ContentError(file, null, "exam needs a practical part: tasks, a checklist, or both")
  const ids = new Set<string>()
  for (const x of [...questions, ...tasks, ...(checklist ? [checklist] : [])]) {
    if (ids.has(x.id)) throw new ContentError(file, null, `duplicate id "${x.id}"`)
    ids.add(x.id)
  }
  const intro = str(o, "intro", file, null, false)
  const minutes = Number(o.minutes ?? 30)
  // intros are prose, so their numbers go stale when questions are added: hold them to the real ones
  const stated: [RegExp, number, (n: string) => string, string][] = [
    [/\bpool of (\d+)/i, questions.length, (n) => `a pool of ${n} questions`, `has ${questions.length}`],
    [/\bdraws (\d+)/i, draw || questions.length, (n) => `it draws ${n}`, `draws ${draw || questions.length}`],
    [/\b(\d+) minutes\b/i, minutes, (n) => `${n} minutes`, `has ${minutes}`],
  ]
  for (const [re, actual, said, real] of stated) {
    const m = re.exec(intro)
    if (!m || Number(m[1]) === actual) continue
    const line = src.split("\n").findIndex((l) => l.includes(m[0])) + 1
    throw new ContentError(file, line || null, `the intro says ${said(m[1])}, but the exam ${real}`)
  }
  const exam: Exam = {
    id: str(o, "id", file, null),
    title: str(o, "title", file, null),
    intro,
    passPercent: Number(o.passPercent ?? 80),
    minutes,
    draw,
    questions,
    practical: {
      intro: str(p, "intro", file, null, false),
      setup: str(p, "setup", file, null, false) || undefined,
      tasks,
      ...(checklist ? { checklist } : {}),
    },
  }
  noEmDash(examProse(exam), src, file)
  return exam
}
