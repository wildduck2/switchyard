import type { SandboxReq } from "../protocol"
import type { Block, FigureAsset } from "../types"
import { ContentError } from "./errors"
import { compileChecklist, compileCommand, compileExercise, compileQuiz, compileTask } from "./items"
import { boundItem, boundNode } from "./sandbox"
import { yamlAt } from "./yaml"

const CALLOUTS = new Set(["note", "tip", "warning", "mistakes"])
const ITEMS = new Set(["quiz", "command", "task", "exercise", "checklist"])

/**
 * Fence languages that are a lesson block rather than code.
 *
 * Exported because a consumer that treats a fence as code -- a syntax highlighter, a copy
 * button -- needs the same list, and a copy of it drifts: `exercise` was missing from one
 * such copy, which highlighted 126 of them as if they were a programming language.
 */
export const BLOCK_LANGS: ReadonlySet<string> = new Set([...CALLOUTS, ...ITEMS, "diagram", "figure"])
/** the block languages whose body is a YAML item: a quiz, a command, a task, an exercise or a checklist */
export const ITEM_LANGS: ReadonlySet<string> = ITEMS
const SHELLS = new Set(["sh", "bash", "shell"])

export interface BlockOptions {
  /** known diagram names; unknown names are an error when given */
  diagrams?: readonly string[]
  /** Resolve and validate a course's committed scene and exported images. */
  resolveFigure?: (name: string) => FigureAsset | undefined
  /**
   * the lesson's effective sandbox. undefined skips the sandbox checks; null means the
   * lesson has none, so tasks and exercises are an error; a requirement bounds `node`.
   */
  sandbox?: SandboxReq | null
}

function compileItem(lang: string, src: string, file: string, at: number) {
  const o = yamlAt(src, file, at + 1)
  switch (lang) {
    case "quiz":
      return compileQuiz(o, file, at)
    case "command":
      return compileCommand(o, file, at)
    case "task":
      return compileTask(o, file, at)
    case "exercise":
      return compileExercise(o, file, at)
    default:
      return compileChecklist(o, file, at)
  }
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
    // A fence of the same length with an info string does not close this block, so the block ends
    // at the next bare fence instead and silently swallows whatever lies between. That has already
    // cost one task. Only flag it where the content is ours to structure: a quiz, task or callout.
    if (ITEMS.has(lang) || CALLOUTS.has(lang)) {
      const nested = inner.findIndex((l) => l.startsWith(fence))
      if (nested >= 0)
        throw new ContentError(
          file,
          bodyLine + start + 1 + nested,
          `\`\`\`${lang} holds a nested ${fence} fence, which ends the block early and drops what follows. ` +
            `Move the example out of the block, or open the block with ${fence}\` instead.`,
        )
    }
    i++ // closing fence
    const at = bodyLine + start
    if (ITEMS.has(lang)) {
      flush()
      const item = compileItem(lang, inner.join("\n"), file, at)
      if ((item.kind === "task" || item.kind === "exercise") && opts.sandbox !== undefined) {
        if (!opts.sandbox) throw new ContentError(file, at, `${item.kind} "${item.id}" needs a sandbox, but this lesson has no sandbox`)
        boundItem(item, opts.sandbox, "lesson", file, at)
      }
      blocks.push(item)
    } else if (CALLOUTS.has(lang)) {
      flush()
      blocks.push({ kind: "callout", tone: lang as "note", title: info.trim() || undefined, md: inner.join("\n").trim() })
    } else if (lang === "figure") {
      flush()
      const name = info.trim()
      if (!/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(name)) {
        throw new ContentError(file, at, "figure fence needs a lowercase, hyphen-separated id, for example ```figure container-vs-vm")
      }
      const figure = opts.resolveFigure?.(name)
      if (!figure) throw new ContentError(file, at, `unknown figure "${name}". Expected figures/${name}.excalidraw and its SVG exports`)
      blocks.push({ kind: "figure", name, caption: inner.join("\n").trim() || undefined, figure })
    } else if (lang === "diagram") {
      flush()
      const name = info.trim()
      if (!name) throw new ContentError(file, at, "diagram fence needs a name, for example ```diagram container-vs-vm")
      if (opts.diagrams && !opts.diagrams.includes(name)) throw new ContentError(file, at, `unknown diagram "${name}". Known: ${opts.diagrams.join(", ")}`)
      blocks.push({ kind: "diagram", name, caption: inner.join("\n").trim() || undefined })
    } else {
      // a command meant for another node's terminal: ```sh node=2
      const n = SHELLS.has(lang) ? /\bnode=(\d+)\b/.exec(info) : null
      if (n && opts.sandbox === null) throw new ContentError(file, at, `this block uses node ${n[1]}, but this lesson has no sandbox`)
      if (n && opts.sandbox) boundNode("this block", Number(n[1]), opts.sandbox, "lesson", file, at)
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
