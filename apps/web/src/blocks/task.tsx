import { CodeIcon, Loader2Icon, PlayIcon, SkipForwardIcon, WrenchIcon } from "lucide-react"
import { useState } from "react"

import { Button } from "@/ui/button"
import { Collapse } from "@/ui/collapse"
import { useRunner } from "@/sandbox/runner-client"
import type { TaskItem } from "@switchyard/kit/types"
import { CheckResults, Hints, type Run, runChecks, SandboxNotice, SetupButton, type TaskProps } from "./checks"
import { CodeBlock } from "./code-block"
import { Confirm } from "./confirm"
import { Feedback, ITEM_GAP, ItemFrame, statusOf } from "./item-frame"
import { Markdown } from "./markdown"
import { openEditor } from "@/sandbox/editor"
import { useSandboxReady } from "@/sandbox/sandbox-status"

export function TaskBlock({ item, state, onResult, exam }: TaskProps<TaskItem>) {
  const node = item.node ?? 1
  const up = useSandboxReady()
  const ready = useSandboxReady(node)
  const editor = useRunner((s) => !!s.sandbox.editor)
  const [runs, setRuns] = useState<Run[]>([])
  const [busy, setBusy] = useState(false)
  const [result, setResult] = useState<boolean | null>(null)
  const [showSolution, setShowSolution] = useState(false)

  const check = async () => {
    setBusy(true)
    setResult(null)
    const ok = await runChecks(item.checks, setRuns, node)
    setBusy(false)
    setResult(ok)
    onResult({ ok, assisted: (showSolution && !state?.ok) || undefined })
  }

  return (
    <ItemFrame
      icon={WrenchIcon}
      kind={exam ? "Practical task" : "Hands-on task"}
      title={item.title}
      status={statusOf(state, result === false)}
      assisted={state?.assisted}
      optional={item.optional}
      node={item.node}
      id={`item-${item.id}`}
    >
      <Markdown className="text-[15px]">{item.goal}</Markdown>
      {item.setup && <SetupButton script={item.setup} node={node} />}
      {item.folder && editor && (
        <div className="flex flex-wrap items-center gap-2 text-sm">
          <Button variant="outline" size="sm" onClick={() => openEditor(item.folder)} disabled={!up}>
            <CodeIcon />
            Open in the editor
          </Button>
        </div>
      )}
      <SandboxNotice node={node} />
      <CheckResults runs={runs} />
      {result === true && (
        <Feedback ok>
          <span className="font-medium">All checks passed.</span>
        </Feedback>
      )}
      {!exam && !state?.ok && <Hints hints={item.hints} />}
      {item.solution && (
        <Collapse open={showSolution} gap={ITEM_GAP}>
          <CodeBlock code={item.solution} lang="sh" title="One way to do it" runnable node={item.node} />
        </Collapse>
      )}
      <div className="flex flex-wrap items-center gap-2">
        <Button onClick={check} disabled={!ready || busy}>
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
        {!exam && !state?.ok && !state?.skipped && (!ready || (state?.tries ?? 0) > 0) && (
          <Button
            variant="ghost"
            className="ms-auto gap-1.5 text-muted-foreground"
            title={ready ? "Moves on without passing, and the lesson stops waiting for it" : "The sandbox is not running, so this cannot be checked yet"}
            onClick={() => onResult({ ok: false, skipped: true })}
          >
            <SkipForwardIcon className="size-4" />
            Skip for now
          </Button>
        )}
      </div>
    </ItemFrame>
  )
}
