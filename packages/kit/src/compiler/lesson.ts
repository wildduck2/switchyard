import type { Lesson, SandboxSpec } from "../types"
import { type BlockOptions, parseBlocks } from "./blocks"
import { frontmatter } from "./frontmatter"
import { links } from "./resources"
import { lessonProse, noEmDash } from "./prose"
import { parseSandboxSpec } from "./sandbox"
import { str, texts } from "./yaml"

export function compileLesson(src: string, file: string, opts: BlockOptions = {}): Lesson {
  const { meta, body, bodyLine } = frontmatter(src.replace(/\r\n/g, "\n"), file)
  const blocks = parseBlocks(body, bodyLine, file, opts)
  const id = str(meta, "id", file, 2)
  const lesson: Lesson = {
    id,
    title: str(meta, "title", file, 2),
    summary: str(meta, "summary", file, 2, false),
    minutes: Number(meta.minutes ?? 10),
    objectives: texts(meta, "objectives", file, 2),
    ...links(meta, file),
    blocks,
  }
  noEmDash(lessonProse(lesson), src, file)
  return lesson
}

/** what the outline needs from a lesson file: its length and its own sandbox, if any */
export interface LessonHead {
  minutes: number
  sandbox?: SandboxSpec
}

/** lesson frontmatter only, used to build the outline cheaply */
export function lessonHead(src: string, file: string): LessonHead {
  const { meta } = frontmatter(src.replace(/\r\n/g, "\n"), file)
  const sandbox = parseSandboxSpec(meta.sandbox, file, 2)
  return sandbox === undefined ? { minutes: Number(meta.minutes ?? 10) } : { minutes: Number(meta.minutes ?? 10), sandbox }
}
