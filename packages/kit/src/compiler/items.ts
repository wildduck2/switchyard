import { MAX_NODES } from "../profile"
import { MAX_EXEC_MS } from "../protocol"
import type { Check, ChecklistItem, ChoiceOption, CommandItem, ExerciseItem, QuizItem, TaskItem } from "../types"
import { ContentError } from "./errors"
import { known, list, type Obj, regexOk, str, texts } from "./yaml"

/** `node:` on a task, exercise or check */
function node(o: Obj, file: string, line: number | null): { node?: number } {
  const v = o.node
  if (v === undefined) return {}
  if (typeof v !== "number" || !Number.isInteger(v) || v < 1 || v > MAX_NODES)
    throw new ContentError(file, line, `"node" must be a whole number from 1 to ${MAX_NODES}`)
  return { node: v }
}

/** `optional: true` on a task or exercise */
function optional(o: Obj, file: string, line: number | null): { optional?: true } {
  if (o.optional === undefined || o.optional === false) return {}
  if (o.optional !== true) throw new ContentError(file, line, `"optional" must be true or false`)
  return { optional: true }
}

/** `folder:` on a task */
function folder(o: Obj, file: string, line: number | null): { folder?: string } {
  const v = o.folder
  if (v === undefined) return {}
  if (typeof v !== "string" || !v.startsWith("/") || v.split("/").includes(".."))
    throw new ContentError(file, line, `"folder" must be an absolute path without ".."`)
  return { folder: v }
}

function checks(o: Obj, file: string, line: number | null): Check[] {
  const raw = list(o, "checks")
  if (!raw.length) throw new ContentError(file, line, `"checks" needs at least one check`)
  return raw.map((c, i) => {
    if (!c || typeof c !== "object") throw new ContentError(file, line, `check ${i + 1} must be a mapping`)
    const co = c as Obj
    const check: Check = { name: str(co, "name", file, line), run: str(co, "run", file, line) }
    known(co, ["name", "run", "expect", "match", "exit", "wait", "within", "timeout", "node"], `check "${check.name}"`, file, line)
    if (co.expect !== undefined) check.expect = String(co.expect).trim()
    if (co.match !== undefined) {
      check.match = String(co.match)
      regexOk(check.match, file, line, `check "${check.name}" match`)
    }
    if (co.exit !== undefined) check.exit = Number(co.exit)
    const secs = (key: "wait" | "within", max: number) => {
      const v = co[key]
      if (v === undefined) return
      if (typeof v !== "number" || !(v > 0) || v > max)
        throw new ContentError(file, line, `check "${check.name}": "${key}" must be a positive number of seconds, at most ${max}`)
      check[key] = v
    }
    secs("wait", 60)
    secs("within", 120)
    if (co.timeout !== undefined) {
      const v = co.timeout
      const max = MAX_EXEC_MS / 1000
      if (typeof v !== "number" || !Number.isInteger(v) || v < 1 || v > max)
        throw new ContentError(file, line, `check "${check.name}": "timeout" must be a whole number of seconds from 1 to ${max}`)
      check.timeout = v
    }
    Object.assign(check, node(co, file, line))
    return check
  })
}

export function compileQuiz(o: Obj, file: string, line: number | null): QuizItem {
  const id = str(o, "id", file, line)
  known(o, ["id", "kind", "question", "options", "multiple", "explain", "shuffle"], `quiz "${id}"`, file, line)
  const options: ChoiceOption[] = list(o, "options").map((op, i) => {
    if (typeof op === "string" || typeof op === "number") return { text: String(op), correct: false }
    const oo = op as Obj
    known(oo, ["text", "correct", "why"], `quiz "${id}" option ${i + 1}`, file, line)
    return { text: str(oo, "text", file, line), correct: oo.correct === true, why: oo.why ? String(oo.why) : undefined }
  })
  if (options.length < 2) throw new ContentError(file, line, `quiz "${id}" needs at least two options`)
  const nCorrect = options.filter((x) => x.correct).length
  if (!nCorrect) throw new ContentError(file, line, `quiz "${id}" has no option marked correct: true`)
  return {
    kind: "quiz",
    id,
    question: str(o, "question", file, line),
    options,
    multiple: o.multiple === true || nCorrect > 1,
    explain: str(o, "explain", file, line, false) || undefined,
    shuffle: o.shuffle !== false,
  }
}

export function compileCommand(o: Obj, file: string, line: number | null): CommandItem {
  const id = str(o, "id", file, line)
  known(o, ["id", "kind", "question", "accept", "pattern", "placeholder", "explain"], `command "${id}"`, file, line)
  const accept = texts(o, "accept", file, line)
  const pattern = str(o, "pattern", file, line, false) || undefined
  if (!accept.length && !pattern) throw new ContentError(file, line, `command "${id}" needs "accept" or "pattern"`)
  if (pattern) regexOk(pattern, file, line, `command "${id}" pattern`)
  if (pattern) {
    const re = new RegExp(pattern)
    for (const a of accept) if (!re.test(a)) throw new ContentError(file, line, `command "${id}": accepted answer "${a}" does not match its own pattern`)
  }
  return {
    kind: "command",
    id,
    question: str(o, "question", file, line),
    accept,
    pattern,
    placeholder: str(o, "placeholder", file, line, false) || undefined,
    explain: str(o, "explain", file, line, false) || undefined,
  }
}

export function compileTask(o: Obj, file: string, line: number | null): TaskItem {
  const id = str(o, "id", file, line)
  known(o, ["id", "title", "goal", "hints", "checks", "solution", "setup", "folder", "node", "optional"], `task "${id}"`, file, line)
  return {
    kind: "task",
    id,
    title: str(o, "title", file, line),
    goal: str(o, "goal", file, line),
    hints: texts(o, "hints", file, line),
    checks: checks(o, file, line),
    solution: str(o, "solution", file, line, false) || undefined,
    setup: str(o, "setup", file, line, false) || undefined,
    ...folder(o, file, line),
    ...node(o, file, line),
    ...optional(o, file, line),
  }
}

export function compileExercise(o: Obj, file: string, line: number | null): ExerciseItem {
  const id = str(o, "id", file, line)
  known(
    o,
    ["id", "title", "prompt", "file", "lang", "starter", "lint", "before", "checks", "hints", "solution", "setup", "node", "optional"],
    `exercise "${id}"`,
    file,
    line,
  )
  const path = str(o, "file", file, line)
  if (!path.startsWith("/")) throw new ContentError(file, line, `exercise "${id}": "file" must be an absolute path in the sandbox`)
  const lint = list(o, "lint").map((l, i) => {
    const lo = l as Obj
    known(lo, ["name", "match", "not"], `exercise "${id}" lint ${i + 1}`, file, line)
    const r = { name: str(lo, "name", file, line), match: lo.match ? String(lo.match) : undefined, not: lo.not ? String(lo.not) : undefined }
    if (r.match) regexOk(r.match, file, line, `lint "${r.name}"`)
    if (r.not) regexOk(r.not, file, line, `lint "${r.name}"`)
    return r
  })
  return {
    kind: "exercise",
    id,
    title: str(o, "title", file, line),
    prompt: str(o, "prompt", file, line),
    file: path,
    lang: str(o, "lang", file, line, false) || "shell",
    starter: o.starter === undefined ? "" : String(o.starter),
    lint,
    before: str(o, "before", file, line, false) || undefined,
    checks: checks(o, file, line),
    hints: texts(o, "hints", file, line),
    solution: o.solution === undefined ? undefined : String(o.solution),
    setup: str(o, "setup", file, line, false) || undefined,
    ...node(o, file, line),
    ...optional(o, file, line),
  }
}

export function compileChecklist(o: Obj, file: string, line: number | null): ChecklistItem {
  const id = str(o, "id", file, line)
  known(o, ["id", "title", "intro", "items"], `checklist "${id}"`, file, line)
  const raw = list(o, "items")
  if (!raw.length) throw new ContentError(file, line, `checklist "${id}" needs at least one item`)
  const seen = new Set<string>()
  const items = raw.map((x, i) => {
    if (!x || typeof x !== "object" || Array.isArray(x)) throw new ContentError(file, line, `checklist "${id}" item ${i + 1} needs an id and a text`)
    known(x as Obj, ["id", "text"], `checklist "${id}" item ${i + 1}`, file, line)
    const entry = { id: str(x as Obj, "id", file, line), text: str(x as Obj, "text", file, line) }
    if (seen.has(entry.id)) throw new ContentError(file, line, `duplicate checklist item "${entry.id}"`)
    seen.add(entry.id)
    return entry
  })
  return { kind: "checklist", id, title: str(o, "title", file, line), intro: str(o, "intro", file, line, false) || undefined, items }
}
