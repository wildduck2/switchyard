import { FileCodeIcon, PlayIcon, SquareTerminalIcon } from "lucide-react"
import { useContext, useMemo } from "react"

import { consoleRuns, runnableCommand } from "@/lib/console"
import { cn } from "@/lib/utils"
import { useScrollable } from "@/lib/use-scrollable"
import { Badge } from "@/ui/badge"
import { Button } from "@/ui/button"
import { runner } from "@/sandbox/runner-client"
import { useHighlighted } from "./highlight"
import { CopyButton, useSandboxReady } from "@/sandbox/sandbox-status"
import { SandboxReqContext } from "@/sandbox/sandbox-gate"

/** the languages a block of shell commands is written in, which frame it as a terminal */
const SHELLS = new Set(["sh", "bash", "shell"])

/**
 * One stretch of output, in a box that scrolls sideways on its own.
 *
 * Output is nearly always columns, which only line up if the lines are not wrapped, so this is the
 * part that scrolls. Keeping it to its own box is what lets the commands above wrap at the width
 * on screen instead of at the width of the widest row of some table further down.
 */
function OutputRun({ lines }: { lines: string[] }) {
  const scroll = useScrollable<HTMLPreElement>("Output", lines)
  return (
    <pre
      {...scroll}
      className="overflow-x-auto px-4 py-3 leading-normal focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset focus-visible:outline-none"
    >
      {lines.map((l, i) => (
        // the space keeps a blank line's box the same height as a line with text in it
        <span key={i} className="block">
          {l || " "}
        </span>
      ))}
    </pre>
  )
}

/** the frame every code sample sits in: duck-ui's code fragment (@gentleduck/docs styles/mdx-code.css) */
const FRAME = "relative my-6 overflow-hidden rounded-lg border bg-code text-sm text-code-foreground"
/** duck-ui's copy button on a code block: a small outlined square on the muted fill */
const SQUARE = "rounded-sm border bg-muted shadow-none hover:bg-accent"

/** whether the sandbox is up, and whether the node a block runs on is */
type RunState = { up: boolean; ready: boolean }

/** "Run": types `code` into the terminal of `node` and runs it, once that node is up */
function RunButton({ code, node = 1, up, ready }: { code: string; node?: number } & RunState) {
  return (
    <Button
      variant="ghost"
      size="sm"
      className={cn(SQUARE, "h-7 shrink-0 gap-1.5 px-2.5 font-mono")}
      disabled={!ready}
      title={ready ? `Type this into the terminal of node ${node} and run it` : up ? `Node ${node} is not running` : "Connect the sandbox to run commands"}
      onClick={() => runner.run(code, node)}
    >
      <PlayIcon className="size-3.5" />
      Run
    </Button>
  )
}

/**
 * A terminal session, as one card per command.
 *
 * The command is the card's header, with its own copy button; what came back sits under the
 * divider. That attaches output to the command that produced it, instead of leaving a session of
 * several commands as one run of lines where it is unclear which output answers which. With `run`
 * (```console runnable), each `$` command that can be typed on its own also gets a Run button.
 */
function ConsoleSession({ code, label, node, run }: { code: string; label: string; node?: number; run?: RunState }) {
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
    <div className="not-prose my-6 flex flex-col gap-3">
      {steps.map((s, i) => (
        <figure key={i} className={cn(FRAME, "my-0")}>
          {s.prompt !== undefined && (
            // the divider belongs to the output; a command that printed nothing must not draw one
            <figcaption className={cn("flex items-start gap-2 py-2 ps-4 pe-2 font-mono leading-7", s.lines && "border-b")}>
              {/* the hanging indent puts a wrapped command's later lines under its first word
                  rather than under the prompt, so the `$` still marks one command and not two */}
              <span className="min-w-0 flex-1 ps-[1.25em] [text-indent:-1.25em]">
                <span className="select-none text-success">{s.prompt} </span>
                <code className="break-words whitespace-pre-wrap text-foreground">{s.text}</code>
              </span>
              {run && s.prompt === "$" && s.text && runnableCommand(s.text) && <RunButton code={s.text} node={node} {...run} />}
              <CopyButton text={s.text ?? ""} label="Copy the command" className={SQUARE} />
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

/**
 * A code sample, framed as duck-ui frames one. A sample with a title, and a block that can run,
 * gets duck-ui's title row with its buttons in it; any other sample keeps only its copy button, in
 * the corner. `runnable` gives it a Run button, as the fence asks with ```sh runnable: a shell block
 * runs whole, and a console session a command at a time. `node` is the sandbox node it runs on
 * (```sh runnable node=2).
 */
export function CodeBlock({ code, lang, title, runnable, node }: { code: string; lang: string; title?: string; runnable?: boolean; node?: number }) {
  const up = useSandboxReady()
  // a page without a sandbox has nothing to run commands in
  const noSandbox = useContext(SandboxReqContext) === null
  const isConsole = lang === "console" || lang === "shellsession"
  const canRun = !!runnable && !noSandbox
  const ready = useSandboxReady(node ?? 1)
  const html = useHighlighted(code, isConsole ? "" : lang)
  // two, because only one of the two bodies is ever mounted and a ref cannot be typed for both
  const htmlBody = useScrollable<HTMLDivElement>("Code", html)
  const plainBody = useScrollable<HTMLPreElement>("Code", code)
  const shell = canRun || SHELLS.has(lang)
  const label = title ?? (isConsole ? "Terminal" : shell ? "Shell" : lang || "Code")

  // a transcript is a run of commands, each with what it printed; it gets a card apiece
  if (isConsole) return <ConsoleSession code={code} label={label} node={node} run={canRun ? { up, ready } : undefined} />

  const Icon = shell ? SquareTerminalIcon : FileCodeIcon
  const buttons = (
    <>
      {canRun && <RunButton code={code} node={node} up={up} ready={ready} />}
      {code && <CopyButton text={code} label="Copy" className={SQUARE} />}
    </>
  )
  const header = title !== undefined || canRun

  return (
    <figure className={cn(FRAME, "not-prose")}>
      {header ? (
        <figcaption className="flex h-11 items-center gap-2 border-b ps-4 pe-2 font-mono text-sm text-muted-foreground">
          <Icon className="size-4 shrink-0" />
          <span className="truncate">{label}</span>
          {node && <Badge variant="secondary">node{node}</Badge>}
          <span className="ms-auto flex items-center gap-1">{buttons}</span>
        </figcaption>
      ) : (
        <>
          <span className="sr-only">{label}</span>
          <span className="absolute end-2 top-2 z-10 flex items-center gap-1">{buttons}</span>
        </>
      )}
      {html ? (
        <div
          {...htmlBody}
          className="overflow-x-auto px-4 py-4 leading-normal [&_pre]:!bg-transparent focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset focus-visible:outline-none"
          dangerouslySetInnerHTML={{ __html: html }}
        />
      ) : (
        <pre
          {...plainBody}
          className="overflow-x-auto px-4 py-4 leading-normal focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset focus-visible:outline-none"
        >
          {code}
        </pre>
      )}
    </figure>
  )
}
