import { CheckCircle2Icon, CircleIcon, FileCode2Icon, PlayIcon, RotateCcwIcon, SkipForwardIcon } from "lucide-react"
import { lazy, Suspense, useMemo, useState } from "react"

import { cn } from "@/lib/utils"
import { Button } from "@/ui/button"
import { Collapse } from "@/ui/collapse"
import { runner } from "@/sandbox/runner-client"
import { exerciseFileMode } from "@switchyard/kit/grading"
import { MAX_EXEC_MS } from "@switchyard/kit/protocol"
import type { ExerciseItem } from "@switchyard/kit/types"
import { CheckResults, Hints, type Run, runChecks, SandboxNotice, SetupButton, setupTimedOut, type TaskProps } from "./checks"
import { CodeBlock } from "./code-block"
import { Confirm } from "./confirm"
import { draftOf, saveDraft } from "./drafts"
import { Feedback, ITEM_GAP, ItemFrame, statusOf } from "./item-frame"
import { Markdown } from "./markdown"
import { useSandboxReady } from "@/sandbox/sandbox-status"

const CodeEditor = lazy(() => import("./code-editor").then((m) => ({ default: m.CodeEditor })))

/** `draft` keys what the learner types, kept across reloads; with none, the editor starts from the last check */
export function ExerciseBlock({ item, state, onResult, exam, draft }: TaskProps<ExerciseItem> & { draft?: string }) {
  const node = item.node ?? 1
  const ready = useSandboxReady(node)
  const solution = item.solution
  const [code, setCode] = useState(() => (draft ? draftOf(draft) : null) ?? (typeof state?.answer === "string" ? state.answer : item.starter))
  const edit = (c: string) => {
    setCode(c)
    if (draft) saveDraft(draft, c)
  }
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
      await runner.writeFile(item.file, code.endsWith("\n") ? code : `${code}\n`, {
        mode: exerciseFileMode(item),
        node,
      })
      if (item.before) {
        // as long as a task's setup: a before step may pull images or download a scanner's database
        const r = await runner.exec(item.before, { node, timeoutMs: MAX_EXEC_MS })
        if (r.timedOut) throw new Error(setupTimedOut)
        if (r.code !== 0) throw new Error(`Could not prepare the check: ${(r.stderr || r.stdout).trim().split("\n").slice(-2).join(" ")}`)
      }
      const ok = lint.every((l) => l.ok) && (await runChecks(item.checks, setRuns, node))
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
    <ItemFrame
      icon={FileCode2Icon}
      kind={exam ? "Practical task" : "Write the code"}
      title={item.title}
      status={statusOf(state, result === false)}
      assisted={state?.assisted}
      optional={item.optional}
      node={item.node}
      id={`item-${item.id}`}
    >
      <Markdown className="text-[15px]">{item.prompt}</Markdown>
      {item.setup && <SetupButton script={item.setup} node={node} />}
      <div className="flex flex-col gap-1.5">
        <div className="flex items-center justify-between gap-2 text-xs text-muted-foreground">
          <span className="font-mono">{item.file}</span>
          <Button variant="ghost" size="sm" className="h-7 gap-1.5 px-2.5 text-muted-foreground" onClick={() => edit(item.starter)}>
            <RotateCcwIcon className="size-3" />
            Start over
          </Button>
        </div>
        <Suspense fallback={<div className="h-[140px] rounded-lg border bg-background" />}>
          <CodeEditor value={code} onChange={edit} lang={item.lang} minHeight={140} />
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
      <SandboxNotice node={node} />
      <CheckResults runs={runs} />
      {result === true && (
        <Feedback ok>
          <span className="font-medium">All checks passed.</span>
        </Feedback>
      )}
      {!exam && !state?.ok && <Hints hints={item.hints} />}
      {solution && (
        <Collapse open={showSolution} gap={ITEM_GAP}>
          <div className="flex flex-col gap-2">
            <CodeBlock code={solution} lang={item.lang} title="One way to write it" runnable={false} />
            <Button variant="outline" size="sm" className="w-fit" onClick={() => edit(solution)}>
              Use this in the editor
            </Button>
          </div>
        </Collapse>
      )}
      <div className="flex flex-wrap items-center gap-2">
        <Button onClick={check} disabled={!ready} loading={busy} icon={<PlayIcon />}>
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
        {!exam && !state?.ok && !state?.skipped && (!ready || (state?.tries ?? 0) > 0) && (
          <Button
            variant="ghost"
            className="ms-auto gap-1.5 text-muted-foreground"
            title={ready ? "Moves on without passing, and the lesson stops waiting for it" : "The sandbox is not running, so this cannot be checked yet"}
            onClick={() => onResult({ ok: false, skipped: true, answer: code })}
          >
            <SkipForwardIcon className="size-4" />
            Skip for now
          </Button>
        )}
      </div>
    </ItemFrame>
  )
}
