import { CheckCircle2Icon, CircleIcon, CircleXIcon, LightbulbIcon, Loader2Icon, WandSparklesIcon } from "lucide-react"
import { useState } from "react"

import { clock, useNow } from "@/lib/time"
import { cn } from "@/lib/utils"
import { useScrollable } from "@/lib/use-scrollable"
import { Button } from "@/ui/button"
import { type CheckOutcome, checkTimeoutMs, runCheck } from "@switchyard/kit/grading"
import type { ItemPatch, ItemState } from "@/progress/store"
import { runner } from "@/sandbox/runner-client"
import { MAX_EXEC_MS } from "@switchyard/kit/protocol"
import type { Check } from "@switchyard/kit/types"
import { Markdown } from "./markdown"
import { useSandbox } from "@/sandbox/sandbox-status"

export type Run = CheckOutcome & { name: string; state: "waiting" | "running" | "done"; within?: number }

/** run a task's checks one by one on the sandbox; a check without `node` runs on `node` */
export async function runChecks(checks: Check[], update: (runs: Run[]) => void, node = 1): Promise<boolean> {
  const runs: Run[] = checks.map((c) => ({ name: c.name, ok: false, state: "waiting", within: c.within }))
  update([...runs])
  for (let i = 0; i < checks.length; i++) {
    runs[i] = { ...runs[i], state: "running" }
    update([...runs])
    const c = checks[i]
    try {
      const out = await runCheck(c, (cmd) => runner.exec(cmd, { node: c.node ?? node, timeoutMs: checkTimeoutMs(c) }))
      runs[i] = { ...runs[i], ...out, state: "done" }
    } catch (e) {
      runs[i] = { ...runs[i], ok: false, reason: (e as Error).message, state: "done" }
    }
    update([...runs])
  }
  return runs.every((r) => r.ok)
}

/** what a failed check printed, in a box that scrolls and so has to be able to take focus */
function CheckOutput({ text }: { text: string }) {
  const scroll = useScrollable<HTMLPreElement>("Check output", text)
  return (
    <pre
      {...scroll}
      className="max-h-32 overflow-auto rounded-md bg-muted/70 px-2 py-1.5 font-mono text-[11px] whitespace-pre-wrap text-foreground/80 focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset focus-visible:outline-none"
    >
      {text}
    </pre>
  )
}

export function CheckResults({ runs }: { runs: Run[] }) {
  if (!runs.length) return null
  return (
    <ul className="flex flex-col divide-y overflow-hidden rounded-lg border text-sm">
      {runs.map((r, i) => (
        <li key={i} className="flex flex-col gap-1.5 px-3 py-2.5 animate-in fade-in-0">
          <div className="flex items-center gap-2.5">
            {r.state === "running" ? (
              <Loader2Icon className="size-4 animate-spin text-muted-foreground" />
            ) : r.state === "waiting" ? (
              <CircleIcon className="size-4 text-muted-foreground/50" />
            ) : r.ok ? (
              <CheckCircle2Icon className="size-4 text-success" />
            ) : (
              <CircleXIcon className="size-4 text-destructive" />
            )}
            <span className={cn(r.state === "waiting" && "text-muted-foreground")}>{r.name}</span>
            {r.state === "running" && r.within && <span className="text-xs text-muted-foreground">waits up to {r.within} s</span>}
          </div>
          {r.state === "done" && !r.ok && (
            <div className="ms-6.5 flex flex-col gap-1 text-xs text-muted-foreground">
              {r.reason && <span>{r.reason}</span>}
              {r.got && <CheckOutput text={r.got.slice(0, 1200)} />}
            </div>
          )}
        </li>
      ))}
    </ul>
  )
}

/** why the checks cannot run yet: no sandbox, or the task's node is not running */
export function SandboxNotice({ node = 1 }: { node?: number }) {
  const sb = useSandbox()
  if (sb.ready && runner.nodeReady(node)) return null
  const text = !sb.ready
    ? sb.state.status === "connected"
      ? sb.label
      : "Connect your sandbox to run the checks."
    : `This task runs on node ${node}, which is not running.`
  return (
    <div className="flex flex-wrap items-center gap-x-3 gap-y-1 rounded-lg border border-dashed px-3 py-2.5 text-sm">
      <span className="text-muted-foreground">{text}</span>
      <a href="#/sandbox" className="font-medium underline underline-offset-4">
        {sb.state.status === "connected" ? "Open the sandbox page" : "Set up the sandbox"}
      </a>
    </div>
  )
}

export function Hints({ hints }: { hints: string[] }) {
  const [n, setN] = useState(0)
  if (!hints.length) return null
  return (
    <div className="flex flex-col gap-2">
      {hints.slice(0, n).map((h, i) => (
        <div key={i} className="flex gap-2 rounded-lg bg-muted/50 px-3 py-2 text-sm animate-in fade-in-0 slide-in-from-top-1">
          <LightbulbIcon className="mt-0.5 size-4 shrink-0 text-warning" />
          <Markdown className="text-sm">{h}</Markdown>
        </div>
      ))}
      {n < hints.length && (
        <Button variant="ghost" size="sm" className="w-fit gap-1.5 text-muted-foreground" onClick={() => setN(n + 1)}>
          <LightbulbIcon className="size-3.5" />
          {n === 0 ? "Show a hint" : "Another hint"}
          {hints.length > 1 && (
            <span className="text-xs tabular-nums">
              ({n + 1}/{hints.length})
            </span>
          )}
        </Button>
      )}
    </div>
  )
}

export interface TaskProps<T> {
  item: T
  state?: ItemState
  onResult: (r: ItemPatch) => void
  /** exam tasks: no solution, no skipping */
  exam?: boolean
}

/** what a setup that ran out of time tells the learner; pulls and downloads it finished stay in the sandbox */
export const setupTimedOut = `The setup did not finish within ${MAX_EXEC_MS / 60_000} minutes. Run it again: what it already downloaded is kept.`

/** runs a task's setup script, what the learner would otherwise type first */
export function SetupButton({ script, node = 1 }: { script: string; node?: number }) {
  const sb = useSandbox()
  const [state, setState] = useState<"idle" | "busy" | "done" | "error">("idle")
  const [err, setErr] = useState("")
  const [since, setSince] = useState(0)
  const now = useNow(state === "busy")
  return (
    <div className="flex flex-wrap items-center gap-2 text-sm">
      <Button
        variant="outline"
        size="sm"
        disabled={!sb.ready || !runner.nodeReady(node) || state === "busy"}
        onClick={async () => {
          setState("busy")
          setSince(Date.now())
          try {
            const r = await runner.exec(script, { node, timeoutMs: MAX_EXEC_MS })
            if (r.timedOut) throw new Error(setupTimedOut)
            if (r.code !== 0) throw new Error((r.stderr || r.stdout).trim().split("\n").slice(-2).join(" ") || `exit ${r.code}`)
            setState("done")
          } catch (e) {
            setErr((e as Error).message)
            setState("error")
          }
        }}
      >
        {state === "busy" ? <Loader2Icon className="animate-spin" /> : <WandSparklesIcon />}
        Prepare the sandbox for this task
      </Button>
      {state === "busy" && <span className="text-muted-foreground tabular-nums">{clock(now - since)}</span>}
      {state === "done" && <span className="text-success">Ready.</span>}
      {state === "error" && <span className="text-destructive">{err}</span>}
    </div>
  )
}
