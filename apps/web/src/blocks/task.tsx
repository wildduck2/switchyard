import { CheckCircle2Icon, CircleIcon, CircleXIcon, FileCode2Icon, LightbulbIcon, Loader2Icon, PlayIcon, RotateCcwIcon, SkipForwardIcon, WandSparklesIcon, WrenchIcon } from "lucide-react"
import { lazy, Suspense, useMemo, useState } from "react"

import { cn } from "@/lib/utils"
import { Button } from "@/ui/button"
import { type CheckOutcome, evaluateCheck } from "@switchyard/kit/grading"
import type { ItemState } from "@/progress/store"
import { runner } from "@/sandbox/runner-client"
import type { Check, ExerciseItem, TaskItem } from "@switchyard/kit/types"
import { CodeBlock } from "./code-block"
import { Confirm } from "./confirm"
import { Feedback, ItemFrame, statusOf } from "./item-frame"
import { Markdown } from "./markdown"
import { useSandbox } from "@/sandbox/sandbox-status"

const CodeEditor = lazy(() => import("./code-editor").then((m) => ({ default: m.CodeEditor })))

type Run = CheckOutcome & { name: string; state: "waiting" | "running" | "done" }

async function runChecks(checks: Check[], update: (runs: Run[]) => void): Promise<boolean> {
  const runs: Run[] = checks.map((c) => ({ name: c.name, ok: false, state: "waiting" }))
  update([...runs])
  for (let i = 0; i < checks.length; i++) {
    runs[i] = { ...runs[i], state: "running" }
    update([...runs])
    const c = checks[i]
    if (c.wait) await new Promise((r) => setTimeout(r, c.wait! * 1000))
    try {
      const res = await runner.exec(c.run, 30_000)
      runs[i] = { ...runs[i], ...evaluateCheck(c, res), state: "done" }
    } catch (e) {
      runs[i] = { ...runs[i], ok: false, reason: (e as Error).message, state: "done" }
    }
    update([...runs])
  }
  return runs.every((r) => r.ok)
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
          </div>
          {r.state === "done" && !r.ok && (
            <div className="ms-6.5 flex flex-col gap-1 text-xs text-muted-foreground">
              {r.reason && <span>{r.reason}</span>}
              {r.got && <pre className="max-h-32 overflow-auto rounded-md bg-muted/70 px-2 py-1.5 font-mono text-[11px] whitespace-pre-wrap text-foreground/80">{r.got.slice(0, 1200)}</pre>}
            </div>
          )}
        </li>
      ))}
    </ul>
  )
}

function SandboxNotice() {
  const sb = useSandbox()
  if (sb.ready) return null
  return (
    <div className="flex flex-wrap items-center gap-x-3 gap-y-1 rounded-lg border border-dashed px-3 py-2.5 text-sm">
      <span className="text-muted-foreground">{sb.state.status === "connected" ? sb.label : "Connect your sandbox to run the checks."}</span>
      <a href="#/sandbox" className="font-medium underline underline-offset-4">
        Set up the sandbox
      </a>
    </div>
  )
}

function Hints({ hints }: { hints: string[] }) {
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
          {hints.length > 1 && <span className="text-xs tabular-nums">
              ({n + 1}/{hints.length})
            </span>}
        </Button>
      )}
    </div>
  )
}

export interface TaskProps<T> {
  item: T
  state?: ItemState
  onResult: (r: { ok: boolean; answer?: unknown; assisted?: boolean; skipped?: boolean }) => void
  /** exam tasks: no solution, no skipping */
  exam?: boolean
}

function SetupButton({ script }: { script: string }) {
  const sb = useSandbox()
  const [state, setState] = useState<"idle" | "busy" | "done" | "error">("idle")
  const [err, setErr] = useState("")
  return (
    <div className="flex flex-wrap items-center gap-2 text-sm">
      <Button
        variant="outline"
        size="sm"
        disabled={!sb.ready || state === "busy"}
        onClick={async () => {
          setState("busy")
          try {
            const r = await runner.exec(script, 120_000)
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
      {state === "done" && <span className="text-success">Ready.</span>}
      {state === "error" && <span className="text-destructive">{err}</span>}
    </div>
  )
}

export function TaskBlock({ item, state, onResult, exam }: TaskProps<TaskItem>) {
  const sb = useSandbox()
  const [runs, setRuns] = useState<Run[]>([])
  const [busy, setBusy] = useState(false)
  const [result, setResult] = useState<boolean | null>(null)
  const [showSolution, setShowSolution] = useState(false)

  const check = async () => {
    setBusy(true)
    setResult(null)
    const ok = await runChecks(item.checks, setRuns)
    setBusy(false)
    setResult(ok)
    onResult({ ok, assisted: (showSolution && !state?.ok) || undefined })
  }

  return (
    <ItemFrame icon={WrenchIcon} kind={exam ? "Practical task" : "Hands-on task"} title={item.title} status={statusOf(state, result === false)} assisted={state?.assisted} id={`item-${item.id}`}>
      <Markdown className="text-[15px]">{item.goal}</Markdown>
      {item.setup && <SetupButton script={item.setup} />}
      <SandboxNotice />
      <CheckResults runs={runs} />
      {result === true && (
        <Feedback ok>
          <span className="font-medium">All checks passed.</span>
        </Feedback>
      )}
      {!exam && !state?.ok && <Hints hints={item.hints} />}
      {showSolution && item.solution && <CodeBlock code={item.solution} lang="sh" title="One way to do it" />}
      <div className="flex flex-wrap items-center gap-2">
        <Button onClick={check} disabled={!sb.ready || busy}>
          {busy ? <Loader2Icon className="animate-spin" /> : <PlayIcon />}
          {busy ? "Checking" : runs.length ? "Check again" : "Check my work"}
        </Button>
        {!exam && item.solution && !showSolution && state?.ok && (
          <Button variant="ghost" className="text-muted-foreground" onClick={() => setShowSolution(true)}>
            Compare with a solution
          </Button>
        )}
        {!exam && item.solution && !showSolution && !state?.ok && (
          <Confirm
            title="Show the solution?"
            description="Try the hints first: you learn more by getting there yourself. The task still needs to pass its checks, and it will be marked as passed with help."
            action="Show solution"
            onConfirm={() => setShowSolution(true)}
          >
            <Button variant="ghost" className="text-muted-foreground">
              Show solution
            </Button>
          </Confirm>
        )}
        {!exam && !state?.ok && !state?.skipped && !sb.ready && (
          <Button variant="ghost" className="ms-auto gap-1.5 text-muted-foreground" onClick={() => onResult({ ok: false, skipped: true })}>
            <SkipForwardIcon className="size-4" />
            Skip for now
          </Button>
        )}
      </div>
    </ItemFrame>
  )
}

export function ExerciseBlock({ item, state, onResult, exam }: TaskProps<ExerciseItem>) {
  const sb = useSandbox()
  const [code, setCode] = useState(() => (typeof state?.answer === "string" ? state.answer : item.starter))
  const [runs, setRuns] = useState<Run[]>([])
  const [busy, setBusy] = useState(false)
  const [result, setResult] = useState<boolean | null>(null)
  const [showSolution, setShowSolution] = useState(false)
  const lint = useMemo(
    () =>
      item.lint.map((l) => ({
        name: l.name,
        ok: (!l.match || new RegExp(l.match, "m").test(code)) && (!l.not || !new RegExp(l.not, "m").test(code)),
      })),
    [item.lint, code],
  )

  const check = async () => {
    setBusy(true)
    setResult(null)
    try {
      await runner.writeFile(item.file, code.endsWith("\n") ? code : `${code}\n`, item.lang === "shell" || item.file.endsWith(".sh") ? 0o755 : 0o644)
      if (item.before) {
        const r = await runner.exec(item.before, 60_000)
        if (r.code !== 0) throw new Error(`Could not prepare the check: ${(r.stderr || r.stdout).trim().split("\n").slice(-2).join(" ")}`)
      }
      const ok = lint.every((l) => l.ok) && (await runChecks(item.checks, setRuns))
      setResult(ok)
      onResult({ ok, answer: code, assisted: (showSolution && !state?.ok) || undefined })
    } catch (e) {
      setRuns([{ name: "Prepare the check", ok: false, reason: (e as Error).message, state: "done" }])
      setResult(false)
    } finally {
      setBusy(false)
    }
  }

  return (
    <ItemFrame icon={FileCode2Icon} kind={exam ? "Practical task" : "Write the code"} title={item.title} status={statusOf(state, result === false)} assisted={state?.assisted} id={`item-${item.id}`}>
      <Markdown className="text-[15px]">{item.prompt}</Markdown>
      {item.setup && <SetupButton script={item.setup} />}
      <div className="flex flex-col gap-1.5">
        <div className="flex items-center justify-between gap-2 text-xs text-muted-foreground">
          <span className="font-mono">{item.file}</span>
          <Button variant="ghost" size="sm" className="h-7 gap-1.5 px-2 text-xs text-muted-foreground" onClick={() => setCode(item.starter)}>
            <RotateCcwIcon className="size-3" />
            Start over
          </Button>
        </div>
        <Suspense fallback={<div className="h-[140px] rounded-lg border bg-background" />}>
          <CodeEditor value={code} onChange={setCode} lang={item.lang} minHeight={140} />
        </Suspense>
      </div>
      {lint.length > 0 && (
        <ul className="flex flex-wrap gap-x-4 gap-y-1 text-xs">
          {lint.map((l) => (
            <li key={l.name} className={cn("inline-flex items-center gap-1.5 transition-colors", l.ok ? "text-success" : "text-muted-foreground")}>
              {l.ok ? <CheckCircle2Icon className="size-3.5" /> : <CircleIcon className="size-3.5" />}
              {l.name}
            </li>
          ))}
        </ul>
      )}
      <SandboxNotice />
      <CheckResults runs={runs} />
      {result === true && (
        <Feedback ok>
          <span className="font-medium">All checks passed.</span>
        </Feedback>
      )}
      {showSolution && item.solution && (
        <div className="flex flex-col gap-2">
          <CodeBlock code={item.solution} lang={item.lang} title="One way to write it" runnable={false} />
          <Button variant="outline" size="sm" className="w-fit" onClick={() => setCode(item.solution!)}>
            Use this in the editor
          </Button>
        </div>
      )}
      <div className="flex flex-wrap items-center gap-2">
        <Button onClick={check} disabled={!sb.ready || busy}>
          {busy ? <Loader2Icon className="animate-spin" /> : <PlayIcon />}
          {busy ? "Checking" : "Save to sandbox and check"}
        </Button>
        {!exam && item.solution && !showSolution && (
          <Confirm
            title="Show a solution?"
            description="Writing it yourself is the point of the exercise. If you look, the exercise is marked as passed with help."
            action="Show solution"
            onConfirm={() => setShowSolution(true)}
          >
            <Button variant="ghost" className="text-muted-foreground">
              Show solution
            </Button>
          </Confirm>
        )}
        {!exam && !state?.ok && !state?.skipped && !sb.ready && (
          <Button variant="ghost" className="ms-auto gap-1.5 text-muted-foreground" onClick={() => onResult({ ok: false, skipped: true, answer: code })}>
            <SkipForwardIcon className="size-4" />
            Skip for now
          </Button>
        )}
      </div>
    </ItemFrame>
  )
}
