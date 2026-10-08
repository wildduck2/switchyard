import { PlayIcon } from "lucide-react"
import { useContext, useEffect, useState } from "react"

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

/** a `console` block: lines starting with "$ " are commands, the rest is output */
function ConsoleBody({ code }: { code: string }) {
  const lines = code.split("\n")
  const scroll = useScrollable<HTMLPreElement>("Terminal session")
  return (
    <pre
      {...scroll}
      className="overflow-x-auto px-4 py-3 font-mono text-[13px] leading-relaxed focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset focus-visible:outline-none"
    >
      {lines.map((l, i) => {
        const cmd = /^\$ ?(.*)$/.exec(l)
        return (
          <div key={i} className={cn("min-h-[1.2em] whitespace-pre", cmd ? "text-foreground" : "text-muted-foreground")}>
            {cmd ? (
              <>
                <span className="select-none text-success">$ </span>
                <span className="font-medium">{cmd[1]}</span>
              </>
            ) : (
              l || " "
            )}
          </div>
        )
      })}
    </pre>
  )
}

/** `node` is the sandbox node a shell block runs on (```sh node=2) */
export function CodeBlock({ code, lang, title, runnable, node }: { code: string; lang: string; title?: string; runnable?: boolean; node?: number }) {
  const sb = useSandbox()
  // a page without a sandbox has nothing to run commands in
  const noSandbox = useContext(SandboxReqContext) === null
  const isConsole = lang === "console" || lang === "shellsession"
  // two, because only one of the two bodies is ever mounted and a ref cannot be typed for both
  const htmlBody = useScrollable<HTMLDivElement>("Code")
  const plainBody = useScrollable<HTMLPreElement>("Code")
  const canRun = (runnable ?? RUNNABLE.has(lang)) && !isConsole && !noSandbox
  const ready = sb.ready && runner.nodeReady(node ?? 1)
  const html = useHighlighted(code, isConsole ? "" : lang)
  const commands = isConsole
    ? code
        .split("\n")
        .flatMap((l) => /^\$ ?(.*)$/.exec(l)?.[1] || [])
        .join("\n")
    : code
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
          {commands && <CopyButton text={commands} label={isConsole ? "Copy the commands" : "Copy"} />}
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
