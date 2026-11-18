import type { Block, Course, Exam, Lesson, Resource, Source } from "../types"
import { ContentError } from "./errors"

/**
 * Course prose does not use the em dash.
 *
 * It is the mark that most gives text away as written in a hurry, and the courses had grown
 * thousands of them. Each one stood in for something more exact: a comma around an aside, a colon
 * before an explanation, a period between two sentences, parentheses around a real aside. So the
 * compiler refuses it in everything a learner reads as words, and names the place.
 *
 * Code keeps its em dashes. A fence, an inline code span, and a task's setup, solution and checks
 * hold what programs really print, and changing a character there would make the lesson lie.
 */
const DASH = "—"

/** a fenced block, its fences included */
const FENCED = /^[ \t]*(`{3,}|~{3,})[^\n]*\n[\s\S]*?\n[ \t]*\1[ \t]*$/gm
/** an inline code span: a run of backticks, then the same run again */
const INLINE = /(`+)(?!`)[\s\S]*?(?<!`)\1(?!`)/g

/** `s` with its code blanked out, character for character, so an index into it is an index into `s` */
const blankCode = (s: string) => s.replace(FENCED, (m) => m.replace(/[^\n]/g, " ")).replace(INLINE, (m) => m.replace(/[^\n]/g, " "))

/** the line of `text` the dash at `at` is on, cut to 40 characters either side */
function around(text: string, at: number): string {
  const start = text.lastIndexOf("\n", at) + 1
  const nl = text.indexOf("\n", at)
  const end = nl < 0 ? text.length : nl
  const a = Math.max(start, at - 40)
  const b = Math.min(end, at + 41)
  return `${a > start ? "..." : ""}${text.slice(a, b).trim()}${b < end ? "..." : ""}`
}

/** the source line holding the dash, found by the words just before it; YAML may have re-quoted them, so shorter probes follow */
function lineOf(src: string, text: string, at: number): number | null {
  const lines = src.split("\n")
  const start = text.lastIndexOf("\n", at) + 1
  for (const n of [24, 12, 6, 0]) {
    const probe = text.slice(Math.max(start, at - n), at + 1)
    const i = lines.findIndex((l) => l.includes(probe))
    if (i >= 0) return i + 1
  }
  return null
}

/** throws at the first em dash outside code in `texts`, with the line of `src` it is on */
export function noEmDash(texts: readonly (string | undefined)[], src: string, file: string): void {
  for (const t of texts) {
    if (!t?.includes(DASH)) continue
    const at = blankCode(t).indexOf(DASH)
    if (at < 0) continue
    throw new ContentError(
      file,
      lineOf(src, t, at),
      `an em dash in prose: "${around(t, at)}". Use a comma, a colon, parentheses or a new sentence instead (docs/authoring.md, Punctuation)`,
    )
  }
}

/** the words a learner reads in a block: its Markdown, captions, questions, goals, hints and check names */
export function blockProse(b: Block): (string | undefined)[] {
  switch (b.kind) {
    case "markdown":
      return [b.md]
    case "callout":
      return [b.title, b.md]
    case "diagram":
    case "figure":
      return [b.caption]
    case "quiz":
      return [b.question, ...b.options.flatMap((o) => [o.text, o.why]), b.explain]
    case "command":
      return [b.question, b.placeholder, b.explain]
    case "task":
      return [b.title, b.goal, ...b.hints, ...b.checks.map((c) => c.name)]
    case "exercise":
      return [b.title, b.prompt, ...b.hints, ...b.lint.map((l) => l.name), ...b.checks.map((c) => c.name)]
    case "checklist":
      return [b.title, b.intro, ...b.items.map((i) => i.text)]
  }
}

export const linkProse = (links: readonly (Source | Resource)[]) => links.flatMap((l) => [l.title, "note" in l ? l.note : undefined])

export const lessonProse = (l: Lesson) => [
  l.title,
  l.summary,
  ...l.objectives,
  ...linkProse(l.sources),
  ...linkProse(l.resources),
  ...l.blocks.flatMap(blockProse),
]

export const examProse = (e: Exam) => [
  e.title,
  e.intro,
  ...e.questions.flatMap(blockProse),
  e.practical.intro,
  ...e.practical.tasks.flatMap(blockProse),
  ...(e.practical.checklist ? blockProse(e.practical.checklist) : []),
]

export const courseProse = (c: Course) => [
  c.title,
  c.tagline,
  c.description,
  c.level,
  ...c.modules.flatMap((m) => [m.title, m.outcome, m.part, ...m.lessons.flatMap((l) => [l.title, l.objective])]),
]
