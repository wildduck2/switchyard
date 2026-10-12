import { CheckCircle2Icon, CircleIcon, CircleXIcon, LightbulbIcon, Loader2Icon, WandSparklesIcon } from "lucide-react"
import { useContext, useState } from "react"

import { clock, useNow } from "@/lib/time"
import { cn } from "@/lib/utils"
import { useScrollable } from "@/lib/use-scrollable"
import { Button } from "@/ui/button"
import { Collapse } from "@/ui/collapse"
import { type CheckOutcome, checkTimeoutMs, runCheck } from "@switchyard/kit/grading"
import type { ItemPatch, ItemState } from "@/progress/store"
import { runner } from "@/sandbox/runner-client"
import { MAX_EXEC_MS } from "@switchyard/kit/protocol"
import type { Check } from "@switchyard/kit/types"
import { ITEM_GAP } from "./item-frame"
import { Markdown } from "./markdown"
import { useSandboxReady, useSandboxStatus } from "@/sandbox/sandbox-status"
import { SandboxReqContext } from "@/sandbox/sandbox-gate"
import { lessonSandboxHref } from "@/sandbox/setup"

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
      className="max-h-32 overflow-auto rounded-md bg-muted/70 px-2 py-1.5 font-mono text-xs whitespace-pre-wrap text-foreground/80 focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset focus-visible:outline-none"
    >
      {text}
    </pre>
  )
}

export function CheckResults({ runs }: { runs: Run[] }) {
  if (!runs.length) return null
  return (
    <Collapse open appear gap={ITEM_GAP}>
      <ul className="flex flex-col divide-y overflow-hidden rounded-lg border text-sm">
        {runs.map((r, i) => (
          <li key={i} className="flex flex-col gap-1.5 px-3 py-2.5">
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
    </Collapse>
  )
}

/** why the checks cannot run yet: no sandbox, or the task's node is not running */
export function SandboxNotice({ node = 1 }: { node?: number }) {
  const sb = useSandboxStatus()
  const up = useSandboxReady(node)
  const req = useContext(SandboxReqContext)
  if (up) return null
  const text = !sb.ready
    ? sb.status === "connected"
      ? sb.label
      : "Connect your sandbox to run the checks."
    : `This task runs on node ${node}, which is not running.`
  return (
    <div className="flex flex-wrap items-center gap-x-3 gap-y-1 rounded-lg border border-dashed px-3 py-2.5 text-sm">
      <span className="text-muted-foreground">{text}</span>
      <a href={lessonSandboxHref(req, window.location.hash.split("?")[0])} className="font-medium underline underline-offset-4">
        {sb.status === "connected" ? "Open the sandbox page" : "Set up the sandbox"}
      </a>
    </div>
  )
}

export function Hints({ hints }: { hints: string[] }) {
  const [n, setN] = useState(0)
  if (!hints.length) return null
  // every hint is there from the start, closed, and opens in place when asked for; the button
  // closes the same way once there are none left. Each carries the space under it, and the list
  // gives the last one's back, so the spacing never jumps.
  return (
    <div className="-mb-2 flex flex-col">
      {hints.map((h, i) => (
        <Collapse key={i} open={i < n}>
          <div className="pb-2">
            <div className="flex gap-2 rounded-lg bg-muted/50 px-3 py-2 text-sm">
              <LightbulbIcon className="mt-0.5 size-4 shrink-0 text-warning" />
              <Markdown className="text-sm">{h}</Markdown>
            </div>
          </div>
        </Collapse>
      ))}
      <Collapse open={n < hints.length}>
        <div className="pb-2">
          <Button variant="ghost" size="sm" className="w-fit gap-1.5 text-muted-foreground" onClick={() => setN((x) => Math.min(x + 1, hints.length))}>
            <LightbulbIcon className="size-3.5" />
            {n === 0 ? "Show a hint" : "Another hint"}
            {hints.length > 1 && (
              <span className="text-xs tabular-nums">
                ({Math.min(n + 1, hints.length)}/{hints.length})
              </span>
            )}
          </Button>
        </div>
      </Collapse>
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
  const ready = useSandboxReady(node)
  const [state, setState] = useState<"idle" | "busy" | "done" | "error">("idle")
  const [err, setErr] = useState("")
  const [since, setSince] = useState(0)
  const now = useNow(state === "busy")
  return (
    <div className="flex flex-wrap items-center gap-2 text-sm">
      <Button
        variant="outline"
        size="sm"
        disabled={!ready || state === "busy"}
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
