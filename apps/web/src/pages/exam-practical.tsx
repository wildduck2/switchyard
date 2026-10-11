import { Loader2Icon, WrenchIcon } from "lucide-react"
import { useState } from "react"

import { cn } from "@/lib/utils"
import { Badge } from "@/ui/badge"
import { Button } from "@/ui/button"
import { progress, useProgress } from "@/progress/store"
import { runner } from "@/sandbox/runner-client"
import { MAX_EXEC_MS } from "@switchyard/kit/protocol"
import type { Exam } from "@switchyard/kit/types"
import { ChecklistBlock } from "@/blocks/checklist"
import { useSandboxReady } from "@/sandbox/sandbox-status"
import { TaskBlock } from "@/blocks/task"
import { setupTimedOut } from "@/blocks/checks"
import { clock, useNow } from "@/lib/time"

/** the ids the practical part needs passed: every task, and the checklist if there is one */
export const practicalIds = (exam: Exam) => [...exam.practical.tasks.map((t) => t.id), ...(exam.practical.checklist ? [exam.practical.checklist.id] : [])]

export function Practical({ exam, examId }: { exam: Exam; examId: string }) {
  const ready = useSandboxReady()
  const state = useProgress((s) => s.exams[examId])
  const { tasks, checklist } = exam.practical
  // a checklist alone needs no sandbox, so there is nothing to reset first
  const [started, setStarted] = useState(!tasks.length)
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState("")
  const [since, setSince] = useState(0)
  const now = useNow(busy)
  const required = practicalIds(exam)
  const passed = required.filter((id) => state?.practical[id]?.ok).length
  if (!required.length) return null

  const start = async () => {
    setBusy(true)
    setSince(Date.now())
    setErr("")
    try {
      await runner.reset("soft")
      if (exam.practical.setup) {
        const r = await runner.exec(exam.practical.setup, { timeoutMs: MAX_EXEC_MS })
        if (r.timedOut) throw new Error(setupTimedOut)
        if (r.code !== 0) throw new Error((r.stderr || r.stdout).trim() || `setup exited ${r.code}`)
      }
      setStarted(true)
    } catch (e) {
      setErr((e as Error).message)
    } finally {
      setBusy(false)
    }
  }

  return (
    <section className="flex flex-col gap-4">
      <div className="flex flex-col gap-4 rounded-xl border bg-card p-5">
        <div className="flex flex-wrap items-start gap-3">
          <WrenchIcon className="mt-0.5 size-5 text-muted-foreground" />
          <div className="min-w-0 flex-1">
            <h2 className="font-semibold">Part 2: practical</h2>
            <p className="text-sm text-muted-foreground">
              {tasks.length
                ? `${tasks.length} task${tasks.length === 1 ? "" : "s"} in your sandbox, graded only by their checks. No hints and no solutions.`
                : "A checklist of things you do yourself and tick off."}{" "}
              {exam.practical.intro}
            </p>
          </div>
          <Badge variant="outline" className={cn("tabular-nums", passed === required.length && "border-success/30 bg-success/10 text-success")}>
            {passed}/{required.length} passed
          </Badge>
        </div>
        {!started && (
          <div className="flex flex-wrap items-center gap-3">
            <Button onClick={start} disabled={!ready || busy}>
              {busy ? <Loader2Icon className="animate-spin" /> : <WrenchIcon />}
              Reset the sandbox and start
            </Button>
            {busy && <span className="text-sm text-muted-foreground tabular-nums">{clock(now - since)}</span>}
            <Button variant="ghost" className="text-muted-foreground" onClick={() => setStarted(true)}>
              Show the tasks without resetting
            </Button>
            {!ready && (
              <a href="#/sandbox" className="text-sm underline underline-offset-4">
                Connect the sandbox first
              </a>
            )}
            {err && <span className="text-sm text-destructive">{err}</span>}
          </div>
        )}
      </div>
      {started &&
        tasks.map((t) => (
          <TaskBlock key={t.id} item={t} exam state={state?.practical[t.id]} onResult={(r) => progress.recordPractical(examId, t.id, r, required)} />
        ))}
      {started && checklist && (
        <ChecklistBlock
          item={checklist}
          kind="Practical"
          state={state?.practical[checklist.id]}
          onResult={(r) => progress.recordPractical(examId, checklist.id, r, required)}
        />
      )}
    </section>
  )
}
