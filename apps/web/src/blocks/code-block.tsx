import { PlayIcon } from "lucide-react"
import { useContext, useEffect, useMemo, useState } from "react"

import { consoleCommandList, consoleRuns } from "@/lib/console"
import { useScrollable } from "@/lib/use-scrollable"
import { Button } from "@/ui/button"
import { runner } from "@/sandbox/runner-client"
import { highlight } from "./highlight"
import { CopyButton, useSandbox } from "@/sandbox/sandbox-status"
import { SandboxReqContext } from "@/sandbox/sandbox-gate"

const RUNNABLE = new Set(["sh", "bash", "shell"])

function useHighlighted(code: string, lang: string) {
  const [html, setHtml] = useState<string | null>(null)
  useEffect(() => {
    let alive = true
    highlight(code, lang).then(
      (h) => alive && setHtml(h),
      () => {},
    )
    return () => {
      alive = false
    }
  }, [code, lang])
  return html
}

/**
 * One stretch of output, in a box that scrolls sideways on its own.
 *
 * Output is nearly always columns, which only line up if the lines are not wrapped, so this is the
 * part that scrolls. Keeping it to its own box is what lets the commands above wrap at the width
 * on screen instead of at the width of the widest row of some table further down.
 */
function OutputRun({ lines }: { lines: string[] }) {
  const scroll = useScrollable<HTMLDivElement>("Output", lines)
  return (
    <div
      {...scroll}
      className="overflow-x-auto rounded-md border bg-background px-3 py-2 focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset focus-visible:outline-none"
    >
      {lines.map((l, i) => (
        <div key={i} className="min-h-[1.2em] whitespace-pre">
          {l || " "}
        </div>
      ))}
    </div>
  )
}

/** a command in a slot of its own, with the prompt kept as it was typed */
function CommandSlot({ prompt, text }: { prompt: string; text: string }) {
  return (
    // the hanging indent puts a wrapped command's later lines under its first word rather than
    // under the prompt, so the `$` still marks one command and not two
    <div className="rounded-md border bg-muted/40 px-3 py-2 ps-[calc(0.75rem+1.25em)] [text-indent:-1.25em]">
      <span className="select-none text-success">{prompt} </span>
      <span className="font-medium break-words whitespace-pre-wrap">{text}</span>
    </div>
  )
}

/**
 * A terminal session as a run of steps: a line under a prompt is a command, everything after it is
 * what came back.
 *
 * Each command sits in a slot of its own and its output hangs directly beneath it in a separate
 * box, so a session of several commands reads as a sequence of pairs rather than one wall of lines
 * where it is unclear which output belongs to which command.
 */
function ConsoleBody({ code }: { code: string }) {
  const steps = useMemo(() => {
    const out: { prompt?: string; text?: string; lines?: string[] }[] = []
    for (const r of consoleRuns(code)) {
      if (r.kind === "command") out.push({ prompt: r.prompt, text: r.text })
      else {
        // trailing blank lines would otherwise show as empty space inside the box
        const lines = [...r.lines]
        while (lines.length && !lines[lines.length - 1].trim()) lines.pop()
        if (!lines.length) continue
        const last = out[out.length - 1]
        if (last && last.prompt !== undefined && last.lines === undefined) last.lines = lines
        else out.push({ lines })
      }
    }
    return out
  }, [code])

  return (
    <div className="space-y-2.5 p-3 font-mono text-[13px] leading-relaxed text-foreground">
      {steps.map((s, i) => (
        <div key={i} className="space-y-1">
          {s.prompt !== undefined && <CommandSlot prompt={s.prompt} text={s.text ?? ""} />}
          {s.lines && <OutputRun lines={s.lines} />}
        </div>
      ))}
    </div>
  )
}

/** `node` is the sandbox node a shell block runs on (```sh node=2) */
export function CodeBlock({ code, lang, title, runnable, node }: { code: string; lang: string; title?: string; runnable?: boolean; node?: number }) {
  const sb = useSandbox()
  // a page without a sandbox has nothing to run commands in
  const noSandbox = useContext(SandboxReqContext) === null
  const isConsole = lang === "console" || lang === "shellsession"
  const canRun = (runnable ?? RUNNABLE.has(lang)) && !isConsole && !noSandbox
  const ready = sb.ready && runner.nodeReady(node ?? 1)
  const html = useHighlighted(code, isConsole ? "" : lang)
  // two, because only one of the two bodies is ever mounted and a ref cannot be typed for both
  const htmlBody = useScrollable<HTMLDivElement>("Code", html)
  const plainBody = useScrollable<HTMLPreElement>("Code", code)
  // one entry per command, so the button can say whether it is handing over one or several
  const cmds = useMemo(() => (isConsole ? consoleCommandList(code) : null), [isConsole, code])
  const commands = cmds ? cmds.join("\n") : code
  const label = title ?? (isConsole ? "Terminal" : canRun ? "Shell" : lang || "Code")

  return (
    <figure className="group/code not-prose my-5 overflow-hidden rounded-lg border bg-card">
      <figcaption className="flex h-9 items-center gap-2 border-b bg-muted/40 ps-3 pe-1 text-xs text-foreground">
        <span className="font-medium">{label}</span>
        {node && <span className="font-mono">node{node}</span>}
        <span className="ms-auto flex items-center gap-0.5">
          {canRun && (
            <Button
              variant="ghost"
              size="sm"
              className="h-7 gap-1.5 px-2 text-xs"
              disabled={!ready}
              title={
                ready
                  ? `Type this into the terminal of node ${node ?? 1} and run it`
                  : sb.ready
                    ? `Node ${node ?? 1} is not running`
                    : "Connect the sandbox to run commands"
              }
              onClick={() => runner.run(code, node ?? 1)}
            >
              <PlayIcon className="size-3" />
              Run
            </Button>
          )}
          {commands && <CopyButton text={commands} label={cmds ? (cmds.length > 1 ? "Copy the commands" : "Copy the command") : "Copy"} />}
        </span>
      </figcaption>
      {isConsole ? (
        <ConsoleBody code={code} />
      ) : html ? (
        <div
          {...htmlBody}
          className="overflow-x-auto px-4 py-3 font-mono text-[13px] leading-relaxed [&_pre]:!bg-transparent focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset focus-visible:outline-none"
          dangerouslySetInnerHTML={{ __html: html }}
        />
      ) : (
        <pre
          {...plainBody}
          className="overflow-x-auto px-4 py-3 font-mono text-[13px] leading-relaxed focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset focus-visible:outline-none"
        >
          {code}
        </pre>
      )}
    </figure>
  )
}
