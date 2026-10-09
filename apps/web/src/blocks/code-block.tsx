import { PlayIcon } from "lucide-react"
import { useContext, useEffect, useMemo, useState } from "react"

import { consoleRuns } from "@/lib/console"
import { cn } from "@/lib/utils"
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
    <div {...scroll} className="overflow-x-auto px-3 py-2 focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset focus-visible:outline-none">
      {lines.map((l, i) => (
        // the space keeps a blank line's box the same height as a line with text in it
        <div key={i} className="whitespace-pre">
          {l || " "}
        </div>
      ))}
    </div>
  )
}

/**
 * A terminal session, as one card per command.
 *
 * The command is the card's header, with its own copy button; what came back sits under the
 * divider. That attaches output to the command that produced it, instead of leaving a session of
 * several commands as one run of lines where it is unclear which output answers which.
 */
function ConsoleSession({ code, label, node }: { code: string; label: string; node?: number }) {
  const steps = useMemo(() => {
    const out: { prompt?: string; text?: string; lines?: string[] }[] = []
    for (const r of consoleRuns(code)) {
      if (r.kind === "command") out.push({ prompt: r.prompt, text: r.text })
      else {
        // trailing blank lines would otherwise show as empty space at the foot of the card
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
    <div className="not-prose my-5 space-y-3">
      {steps.map((s, i) => (
        <figure key={i} className="overflow-hidden rounded-lg border bg-card font-mono text-[13px] leading-relaxed text-foreground">
          {s.prompt !== undefined && (
            // the divider belongs to the output; a command that printed nothing must not draw one
            <figcaption className={cn("flex items-start gap-2 bg-muted/40 px-3 py-2", s.lines && "border-b")}>
              {/* the hanging indent puts a wrapped command's later lines under its first word
                  rather than under the prompt, so the `$` still marks one command and not two */}
              <span className="min-w-0 flex-1 ps-[1.25em] [text-indent:-1.25em]">
                <span className="select-none text-success">{s.prompt} </span>
                <span className="font-medium break-words whitespace-pre-wrap">{s.text}</span>
              </span>
              {/* the button is taller than the line box, so it is pulled into it: the command
                  sets the slot height, and the click target stays 28px */}
              <span className="-my-1 -me-1.5 shrink-0">
                <CopyButton text={s.text ?? ""} label="Copy the command" />
              </span>
            </figcaption>
          )}
          {s.lines && <OutputRun lines={s.lines} />}
          {i === 0 && (node || label !== "Terminal") && (
            <span className="sr-only">
              {label}
              {node ? ` node${node}` : ""}
            </span>
          )}
        </figure>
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
  const label = title ?? (isConsole ? "Terminal" : canRun ? "Shell" : lang || "Code")

  // a transcript is a run of commands, each with what it printed; it gets a card apiece
  if (isConsole) return <ConsoleSession code={code} label={label} node={node} />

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
          {code && <CopyButton text={code} label="Copy" />}
        </span>
      </figcaption>
      {html ? (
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
