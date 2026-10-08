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
      className="overflow-x-auto text-muted-foreground focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset focus-visible:outline-none"
    >
      {lines.map((l, i) => (
        <div key={i} className="min-h-[1.2em] whitespace-pre">
          {l || " "}
        </div>
      ))}
    </div>
  )
}

/** a terminal session: a line under a prompt is a command, and everything else is what came back */
function ConsoleBody({ code }: { code: string }) {
  const runs = useMemo(() => consoleRuns(code), [code])
  return (
    <div className="px-4 py-3 font-mono text-[13px] leading-relaxed">
      {runs.map((r, i) =>
        r.kind === "output" ? (
          <OutputRun key={i} lines={r.lines} />
        ) : (
          // the hanging indent puts a wrapped command's later lines under its first word rather
          // than under the prompt, so the `$` still marks one command and not two
          <div key={i} className="min-h-[1.2em] ps-[1.25em] text-foreground not-first:mt-2.5 [text-indent:-1.25em]">
            <span className="select-none text-success">{r.prompt} </span>
            <span className="font-medium break-words whitespace-pre-wrap">{r.text}</span>
          </div>
        ),
      )}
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
      <figcaption className="flex h-9 items-center gap-2 border-b bg-muted/40 ps-3 pe-1 text-xs text-muted-foreground">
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
