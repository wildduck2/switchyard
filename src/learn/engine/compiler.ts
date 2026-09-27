/**
 * Turns course sources into the typed content model. Pure functions (no fs), so the
 * Vite plugin can run them at build time and tests can run them directly.
 *
 * Lesson format: Markdown with YAML frontmatter. Fenced blocks with these languages are
 * interactive and are parsed as YAML (quiz, command, task, exercise) or Markdown
 * (note, tip, warning, mistakes). A `diagram` fence names a diagram component.
 */
import { parse as parseYaml } from "yaml"

import type {
  Block,
  Check,
  ChoiceOption,
  CommandItem,
  Course,
  Exam,
  ExerciseItem,
  Lesson,
  LessonRef,
  QuizItem,
  Resource,
  ResourceKind,
  Source,
  TaskItem,
} from "./types.ts"
import { RESOURCE_KINDS } from "./types"

export class ContentError extends Error {
  constructor(file: string, line: number | null, msg: string) {
    super(`${file}${line ? `:${line}` : ""}: ${msg}`)
    this.name = "ContentError"
  }
}

type Obj = Record<string, unknown>

const INCLUDE = /^([ \t]*)@include[ \t]+(\S+)[ \t]*$/

/**
 * Expands `@include path` lines, so several tasks can share one setup script (a capstone
 * checkpoint, say). The directive must be alone on its line; the included text gets the
 * directive's indentation, so it works inside YAML block scalars. Paths are relative to
 * the including file and must stay inside its folder. `read` returns a file's text and
 * `seen` collects every included path (for watch lists).
 */
export function expandIncludes(src: string, file: string, read: (path: string) => string, seen: string[] = [], depth = 0): string {
  if (!src.includes("@include")) return src
  const dir = file.includes("/") ? file.slice(0, file.lastIndexOf("/") + 1) : ""
  return src
    .split("\n")
    .map((line, i) => {
      const m = INCLUDE.exec(line)
      if (!m) return line
      const [, indent, rel] = m
      if (rel.startsWith("/") || rel.split("/").includes("..")) throw new ContentError(file, i + 1, `@include "${rel}" must be a relative path inside the lesson's folder`)
      if (depth > 4) throw new ContentError(file, i + 1, `@include "${rel}" is nested too deeply`)
      const target = dir + rel
      let text: string
      try {
        text = read(target)
      } catch {
        throw new ContentError(file, i + 1, `@include "${rel}": file not found`)
      }
      seen.push(target)
      text = expandIncludes(text.replace(/\n$/, ""), target, read, seen, depth + 1)
      return text
        .split("\n")
        .map((l) => (l ? indent + l : l))
        .join("\n")
    })
    .join("\n")
}

const CALLOUTS = new Set(["note", "tip", "warning", "mistakes"])
const ITEMS = new Set(["quiz", "command", "task", "exercise"])

function yamlAt(src: string, file: string, line: number): Obj {
  try {
    const v = parseYaml(src)
    if (!v || typeof v !== "object" || Array.isArray(v)) throw new Error("expected a YAML mapping")
    return v as Obj
  } catch (e) {
    throw new ContentError(file, line, `invalid YAML: ${(e as Error).message}`)
  }
}

const str = (o: Obj, k: string, file: string, line: number | null, required = true): string => {
  const v = o[k]
  if (v === undefined || v === null || v === "") {
    if (required) throw new ContentError(file, line, `missing "${k}"`)
    return ""
  }
  if (typeof v !== "string" && typeof v !== "number") throw new ContentError(file, line, `"${k}" must be text`)
  return String(v).replace(/\s+$/, "")
}

const list = (o: Obj, k: string): unknown[] => {
  const v = o[k]
  if (v === undefined || v === null) return []
  return Array.isArray(v) ? v : [v]
}

/** a list of plain text entries; a stray "key: value" inside an entry would otherwise become an object */
const texts = (o: Obj, k: string, file: string, line: number | null): string[] =>
  list(o, k).map((v, i) => {
    if (typeof v !== "string" && typeof v !== "number") throw new ContentError(file, line, `"${k}" entry ${i + 1} must be text (quote it if it contains ": ")`)
    return String(v)
  })

function regexOk(p: string, file: string, line: number | null, what: string) {
  try {
    new RegExp(p)
  } catch (e) {
    throw new ContentError(file, line, `${what} is not a valid regular expression: ${(e as Error).message}`)
  }
}

function checks(o: Obj, file: string, line: number | null): Check[] {
  const raw = list(o, "checks")
  if (!raw.length) throw new ContentError(file, line, `"checks" needs at least one check`)
  return raw.map((c, i) => {
    if (!c || typeof c !== "object") throw new ContentError(file, line, `check ${i + 1} must be a mapping`)
    const co = c as Obj
    const check: Check = { name: str(co, "name", file, line), run: str(co, "run", file, line) }
    if (co.expect !== undefined) check.expect = String(co.expect).trim()
    if (co.match !== undefined) {
      check.match = String(co.match)
      regexOk(check.match, file, line, `check "${check.name}" match`)
    }
    if (co.exit !== undefined) check.exit = Number(co.exit)
    if (co.wait !== undefined) check.wait = Number(co.wait)
    return check
  })
}

export function compileQuiz(o: Obj, file: string, line: number | null): QuizItem {
  const id = str(o, "id", file, line)
  const options: ChoiceOption[] = list(o, "options").map((op) => {
    if (typeof op === "string" || typeof op === "number") return { text: String(op), correct: false }
    const oo = op as Obj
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
  return {
    kind: "task",
    id: str(o, "id", file, line),
    title: str(o, "title", file, line),
    goal: str(o, "goal", file, line),
    hints: texts(o, "hints", file, line),
    checks: checks(o, file, line),
    solution: str(o, "solution", file, line, false) || undefined,
    setup: str(o, "setup", file, line, false) || undefined,
  }
}

export function compileExercise(o: Obj, file: string, line: number | null): ExerciseItem {
  const id = str(o, "id", file, line)
  const path = str(o, "file", file, line)
  if (!path.startsWith("/")) throw new ContentError(file, line, `exercise "${id}": "file" must be an absolute path in the sandbox`)
  const lint = list(o, "lint").map((l) => {
    const lo = l as Obj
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
    solution: o.solution === undefined ? undefined : String(o.solution),
    setup: str(o, "setup", file, line, false) || undefined,
  }
}

function url(v: string, file: string, what: string) {
  if (!/^https:\/\/[^\s/]+\.[^\s]+$/.test(v)) throw new ContentError(file, null, `${what}: "${v}" is not an https:// URL`)
  return v
}

function sources(o: Obj, file: string): Source[] {
  return list(o, "sources").map((s) => {
    if (typeof s === "string") return { title: s.replace(/^https?:\/\/(www\.)?/, ""), url: url(s, file, "source") }
    const so = s as Obj
    return { title: str(so, "title", file, null), url: url(str(so, "url", file, null), file, "source") }
  })
}

export function resources(o: Obj, file: string): Resource[] {
  return list(o, "resources").map((r, i) => {
    if (!r || typeof r !== "object") throw new ContentError(file, null, `resource ${i + 1} must be a mapping with title, url and kind`)
    const ro = r as Obj
    const title = str(ro, "title", file, null)
    const kind = str(ro, "kind", file, null) as ResourceKind
    if (!RESOURCE_KINDS.includes(kind)) throw new ContentError(file, null, `resource "${title}": kind "${kind}" must be one of ${RESOURCE_KINDS.join(", ")}`)
    const note = str(ro, "note", file, null, false) || undefined
    if (note && /\]\(/.test(note)) throw new ContentError(file, null, `resource "${title}": the note is shown inside the link, so it cannot contain links`)
    return { title, url: url(str(ro, "url", file, null), file, `resource "${title}"`), kind, note }
  })
}

function links(meta: Obj, file: string) {
  const s = sources(meta, file)
  const r = resources(meta, file)
  const seen = new Set<string>()
  for (const l of [...s, ...r]) {
    const k = l.url.replace(/\/$/, "")
    if (seen.has(k)) throw new ContentError(file, null, `link listed twice: ${l.url}`)
    seen.add(k)
  }
  return { sources: s, resources: r }
}

/** split "---\nyaml\n---\nbody" */
function frontmatter(src: string, file: string): { meta: Obj; body: string; bodyLine: number } {
  const m = /^---\r?\n([\s\S]*?)\r?\n---\r?\n?/.exec(src)
  if (!m) throw new ContentError(file, 1, "missing YAML frontmatter (--- … ---)")
  return { meta: yamlAt(m[1], file, 2), body: src.slice(m[0].length), bodyLine: m[0].split("\n").length }
}

export function compileLesson(src: string, file: string, opts: { diagrams?: readonly string[] } = {}): Lesson {
  const { meta, body, bodyLine } = frontmatter(src.replace(/\r\n/g, "\n"), file)
  const blocks: Block[] = []
  const lines = body.split("\n")
  let md: string[] = []
  const flush = () => {
    const text = md.join("\n").trim()
    if (text) blocks.push({ kind: "markdown", md: text })
    md = []
  }
  let i = 0
  while (i < lines.length) {
    const open = /^(`{3,}|~{3,})\s*([\w-]*)\s*(.*)$/.exec(lines[i])
    if (!open) {
      md.push(lines[i++])
      continue
    }
    const [, fence, lang, info] = open
    const start = i
    const inner: string[] = []
    i++
    while (i < lines.length && !(lines[i].startsWith(fence) && lines[i].slice(fence.length).trim() === "")) inner.push(lines[i++])
    if (i >= lines.length) throw new ContentError(file, bodyLine + start, `unclosed code fence`)
    i++ // closing fence
    const at = bodyLine + start
    if (ITEMS.has(lang)) {
      flush()
      const o = yamlAt(inner.join("\n"), file, at + 1)
      blocks.push(
        lang === "quiz"
          ? compileQuiz(o, file, at)
          : lang === "command"
            ? compileCommand(o, file, at)
            : lang === "task"
              ? compileTask(o, file, at)
              : compileExercise(o, file, at),
      )
    } else if (CALLOUTS.has(lang)) {
      flush()
      blocks.push({ kind: "callout", tone: lang as "note", title: info.trim() || undefined, md: inner.join("\n").trim() })
    } else if (lang === "diagram") {
      flush()
      const name = info.trim()
      if (!name) throw new ContentError(file, at, "diagram fence needs a name, for example ```diagram container-vs-vm")
      if (opts.diagrams && !opts.diagrams.includes(name)) throw new ContentError(file, at, `unknown diagram "${name}". Known: ${opts.diagrams.join(", ")}`)
      blocks.push({ kind: "diagram", name, caption: inner.join("\n").trim() || undefined })
    } else {
      md.push(lines.slice(start, i).join("\n"))
    }
  }
  flush()

  const seen = new Set<string>()
  for (const b of blocks) {
    if (!("id" in b)) continue
    if (seen.has(b.id)) throw new ContentError(file, null, `duplicate item id "${b.id}"`)
    seen.add(b.id)
  }

  const id = str(meta, "id", file, 2)
  return {
    id,
    title: str(meta, "title", file, 2),
    summary: str(meta, "summary", file, 2, false),
    minutes: Number(meta.minutes ?? 10),
    objectives: texts(meta, "objectives", file, 2),
    ...links(meta, file),
    blocks,
  }
}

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

/**
 * Course outline. `lessonInfo` tells which lesson files exist (and their minutes) so the
 * outline can mark planned lessons, and `exams` which modules have an exam file.
 */
export function compileCourse(src: string, file: string, lessonInfo: Map<string, { minutes: number }>, exams: Set<string>): Course {
  const o = yamlAt(src, file, 1)
  const sb = (o.sandbox ?? {}) as Obj
  const modules = list(o, "modules").map((m) => {
    const mo = m as Obj
    const mid = str(mo, "id", file, null)
    const lessons: LessonRef[] = list(mo, "lessons").map((l) => {
      const lo = l as Obj
      const id = str(lo, "id", file, null)
      const info = lessonInfo.get(`${mid}/${id}`)
      return { id, title: str(lo, "title", file, null), objective: str(lo, "objective", file, null, false), ready: !!info, minutes: info?.minutes }
    })
    return { id: mid, title: str(mo, "title", file, null), outcome: str(mo, "outcome", file, null, false), lessons, hasExam: exams.has(mid) }
  })
  return {
    id: str(o, "id", file, null),
    title: str(o, "title", file, null),
    tagline: str(o, "tagline", file, null, false),
    description: str(o, "description", file, null, false),
    level: str(o, "level", file, null, false),
    sandbox: { image: str(sb, "image", file, null, false), notes: str(sb, "notes", file, null, false) },
    modules,
  }
}

/** a lesson's links from its frontmatter only, for the Resources index */
export function lessonLinks(src: string, file: string): { sources: Source[]; resources: Resource[] } {
  return links(frontmatter(src.replace(/\r\n/g, "\n"), file).meta, file)
}

/** course-wide resources from course.yaml */
export function courseResources(src: string, file: string): Resource[] {
  return resources(yamlAt(src, file, 1), file)
}

/** lesson frontmatter only, used to build the outline cheaply */
export function lessonMinutes(src: string, file: string): number {
  const { meta } = frontmatter(src.replace(/\r\n/g, "\n"), file)
  return Number(meta.minutes ?? 10)
}
