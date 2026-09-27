import type { Block } from "../types"
import { ContentError } from "./errors"
import { compileCommand, compileExercise, compileQuiz, compileTask } from "./items"
import { yamlAt } from "./yaml"

const CALLOUTS = new Set(["note", "tip", "warning", "mistakes"])
const ITEMS = new Set(["quiz", "command", "task", "exercise"])

export interface BlockOptions {
  /** known diagram names; unknown names are an error when given */
  diagrams?: readonly string[]
}

/** split a lesson body into Markdown, callouts, diagrams and interactive items */
export function parseBlocks(body: string, bodyLine: number, file: string, opts: BlockOptions): Block[] {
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
  return blocks
}
