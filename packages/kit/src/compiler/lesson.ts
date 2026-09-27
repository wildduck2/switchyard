import type { Lesson } from "../types"
import { type BlockOptions, parseBlocks } from "./blocks"
import { frontmatter } from "./frontmatter"
import { links } from "./resources"
import { str, texts } from "./yaml"

export function compileLesson(src: string, file: string, opts: BlockOptions = {}): Lesson {
  const { meta, body, bodyLine } = frontmatter(src.replace(/\r\n/g, "\n"), file)
  const blocks = parseBlocks(body, bodyLine, file, opts)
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

/** lesson frontmatter only, used to build the outline cheaply */
export function lessonMinutes(src: string, file: string): number {
  const { meta } = frontmatter(src.replace(/\r\n/g, "\n"), file)
  return Number(meta.minutes ?? 10)
}
