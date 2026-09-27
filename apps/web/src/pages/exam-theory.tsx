import {
  ArrowLeftIcon,
  ArrowRightIcon,
  CheckCircle2Icon,
  CircleXIcon,
  ClockIcon,
  FileCheck2Icon,
  FlagIcon,
  RotateCcwIcon,
  TimerIcon,
  TrophyIcon,
} from "lucide-react"
import { useEffect, useMemo, useState } from "react"

import { cn } from "@/lib/utils"
import { Badge } from "@/ui/badge"
import { Button } from "@/ui/button"
import { gradeCommand, gradeQuiz, seededOrder } from "@switchyard/kit/grading"
import { bestAttempt, type ExamAttempt, progress, useProgress } from "@/progress/store"
import type { CommandItem, Exam, QuizItem } from "@switchyard/kit/types"
import { Confirm } from "@/blocks/confirm"
import { InlineMarkdown, Markdown } from "@/blocks/markdown"
import { OptionList } from "@/blocks/quiz"

type Q = QuizItem | CommandItem

function newAttempt(exam: Exam): ExamAttempt {
  const id = `${Date.now().toString(36)}${Math.random().toString(36).slice(2, 6)}`
  const n = exam.draw > 0 ? Math.min(exam.draw, exam.questions.length) : exam.questions.length
  const picked = seededOrder(exam.questions.length, id).slice(0, n)
  const questions = picked.map((i) => exam.questions[i].id)
  const orders: Record<string, number[]> = {}
  for (const q of exam.questions)
    if (q.kind === "quiz" && questions.includes(q.id)) orders[q.id] = q.shuffle ? seededOrder(q.options.length, id + q.id) : q.options.map((_, i) => i)
  const now = Date.now()
  return { id, started: now, deadline: now + exam.minutes * 60_000, questions, orders, answers: {} }
}

function isCorrect(q: Q, a: number[] | string | undefined) {
  if (a === undefined) return false
  return q.kind === "quiz" ? gradeQuiz(q, a as number[]) : gradeCommand(q, a as string)
}

/** the attempt's questions that are still in the exam; a course update may have removed some */
function questionsOf(exam: Exam, a: ExamAttempt) {
  const byId = new Map(exam.questions.map((q) => [q.id, q]))
  return a.questions.flatMap((id) => byId.get(id) ?? [])
}

function finish(exam: Exam, key: string, a: ExamAttempt) {
  const qs = questionsOf(exam, a)
  const correct = qs.filter((q) => isCorrect(q, a.answers[q.id])).length
  const score = qs.length ? (correct / qs.length) * 100 : 0
  progress.saveAttempt(key, { ...a, finished: Date.now(), correct, score, passed: score >= exam.passPercent })
}

const answered = (a: number[] | string | undefined) => (Array.isArray(a) ? a.length > 0 : !!a?.trim())

function clock(ms: number) {
  const s = Math.max(0, Math.ceil(ms / 1000))
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`
}

function useNow(active: boolean) {
  const [now, setNow] = useState(Date.now())
  useEffect(() => {
    if (!active) return
    const t = setInterval(() => setNow(Date.now()), 500)
    return () => clearInterval(t)
  }, [active])
  return now
}

function Attempt({ exam, examId, attempt }: { exam: Exam; examId: string; attempt: ExamAttempt }) {
  const [i, setI] = useState(0)
  const now = useNow(true)
  const qs = useMemo(() => questionsOf(exam, attempt), [exam, attempt])
  const left = attempt.deadline - now
  const q = qs[Math.min(i, qs.length - 1)]
  const unanswered = qs.filter((x) => !answered(attempt.answers[x.id])).length

  useEffect(() => {
    if (left <= 0 || !qs.length) finish(exam, examId, attempt)
  }, [left, qs.length, exam, examId, attempt])

  if (!q) return null
  const a = attempt.answers[q.id]

  const setAnswer = (v: number[] | string) => progress.saveAttempt(examId, { ...attempt, answers: { ...attempt.answers, [q.id]: v } })

  return (
    <section className="flex flex-col gap-5 rounded-xl border bg-card p-5">
      <div className="flex flex-wrap items-center gap-3">
        <span className="text-sm font-semibold">
          Question {i + 1} of {qs.length}
        </span>
        <span
          className={cn(
            "ms-auto inline-flex items-center gap-1.5 rounded-md border px-2 py-1 font-mono text-sm tabular-nums",
            left < 120_000 && "border-warning/50 text-warning",
          )}
        >
          <TimerIcon className="size-3.5" />
          {clock(left)}
        </span>
      </div>
      <nav className="flex flex-wrap gap-1.5" aria-label="Questions">
        {qs.map(({ id }, n) => (
          <button
            key={id}
            type="button"
            onClick={() => setI(n)}
            aria-current={n === i}
            className={cn(
              "size-8 rounded-md border text-xs font-medium tabular-nums transition-colors",
              answered(attempt.answers[id]) ? "border-foreground/30 bg-accent" : "text-muted-foreground",
              n === i && "border-primary bg-primary text-primary-foreground",
            )}
          >
            {n + 1}
          </button>
        ))}
      </nav>
      <div key={q.id} className="flex flex-col gap-4 animate-in fade-in-0 duration-200">
        <div className="flex flex-col gap-1">
          <InlineMarkdown className="text-base leading-7 font-medium">{q.question}</InlineMarkdown>
          {q.kind === "quiz" && q.multiple && <span className="text-xs text-muted-foreground">Select all that apply.</span>}
        </div>
        {q.kind === "quiz" ? (
          <OptionList
            item={q}
            order={attempt.orders[q.id] ?? q.options.map((_, n) => n)}
            selected={(a as number[] | undefined) ?? []}
            onToggle={(o) => {
              const cur = (a as number[] | undefined) ?? []
              setAnswer(q.multiple ? (cur.includes(o) ? cur.filter((x) => x !== o) : [...cur, o]) : [o])
            }}
          />
        ) : (
          <label className="flex h-10 items-center gap-2 rounded-lg border bg-background px-3 font-mono text-sm focus-within:ring-2 focus-within:ring-ring/40">
            <span className="text-success select-none">$</span>
            <input
              value={(a as string | undefined) ?? ""}
              onChange={(e) => setAnswer(e.currentTarget.value)}
              spellCheck={false}
              autoCapitalize="off"
              autoComplete="off"
              placeholder={q.placeholder ?? "docker …"}
              className="min-w-0 flex-1 bg-transparent outline-none placeholder:text-muted-foreground/60"
              aria-label="Your command"
            />
          </label>
        )}
      </div>
      <div className="flex flex-wrap items-center gap-2 border-t pt-4">
        <Button variant="outline" onClick={() => setI(i - 1)} disabled={i === 0}>
          <ArrowLeftIcon />
          Previous
        </Button>
        {i < qs.length - 1 ? (
          <Button variant="outline" onClick={() => setI(i + 1)}>
            Next
            <ArrowRightIcon />
          </Button>
        ) : null}
        <Confirm
          title="Submit your answers?"
          description={
            unanswered
              ? `${unanswered} question${unanswered === 1 ? " is" : "s are"} still unanswered and will count as wrong.`
              : "You answered every question. You cannot change answers after submitting."
          }
          action="Submit"
          onConfirm={() => finish(exam, examId, attempt)}
        >
          <Button className="ms-auto">
            <FlagIcon />
            Submit
          </Button>
        </Confirm>
      </div>
    </section>
  )
}

function Review({ exam, attempt }: { exam: Exam; attempt: ExamAttempt }) {
  return (
    <ol className="flex flex-col gap-3">
      {questionsOf(exam, attempt).map((q, n) => {
        const a = attempt.answers[q.id]
        const ok = isCorrect(q, a)
        return (
          <li key={q.id} className={cn("flex flex-col gap-3 rounded-xl border p-4", ok ? "border-success/25" : "border-destructive/25")}>
            <div className="flex items-start gap-2">
              {ok ? <CheckCircle2Icon className="mt-1 size-4 shrink-0 text-success" /> : <CircleXIcon className="mt-1 size-4 shrink-0 text-destructive" />}
              <InlineMarkdown className="leading-7 font-medium">{`${n + 1}. ${q.question}`}</InlineMarkdown>
            </div>
            {q.kind === "quiz" ? (
              <OptionList
                item={q}
                order={attempt.orders[q.id] ?? q.options.map((_, i) => i)}
                selected={(a as number[]) ?? []}
                onToggle={() => {}}
                reveal="all"
                disabled
              />
            ) : (
              <div className="flex flex-col gap-1 text-sm">
                <span>
                  Your answer: <code className="rounded bg-muted px-1.5 py-0.5 font-mono">{(a as string) || "(none)"}</code>
                </span>
                {!ok && (
                  <span className="text-muted-foreground">
                    Accepted: <code className="rounded bg-muted px-1.5 py-0.5 font-mono text-foreground">{q.accept[0]}</code>
                  </span>
                )}
              </div>
            )}
            {q.explain && <Markdown className="text-sm text-muted-foreground">{q.explain}</Markdown>}
          </li>
        )
      })}
    </ol>
  )
}

export function Theory({ exam, examId }: { exam: Exam; examId: string }) {
  const state = useProgress((s) => s.exams[examId])
  const [reviewing, setReviewing] = useState<string | null>(null)
  const attempts = state?.attempts ?? []
  const open = attempts.find((a) => !a.finished)
  const finished = attempts.filter((a) => a.finished)
  const last = finished[finished.length - 1]
  const best = state ? bestAttempt(state) : null
  const n = exam.draw > 0 ? Math.min(exam.draw, exam.questions.length) : exam.questions.length
  const shown = reviewing ? finished.find((a) => a.id === reviewing) : null

  if (open) return <Attempt exam={exam} examId={examId} attempt={open} />

  return (
    <section className="flex flex-col gap-5">
      <div className="flex flex-col gap-4 rounded-xl border bg-card p-5">
        <div className="flex flex-wrap items-start gap-3">
          <FileCheck2Icon className="mt-0.5 size-5 text-muted-foreground" />
          <div className="min-w-0 flex-1">
            <h2 className="font-semibold">Part 1: theory</h2>
            <p className="text-sm text-muted-foreground">
              {n} questions drawn from a pool of {exam.questions.length}, {exam.minutes} minutes, {exam.passPercent}% to pass. Every attempt draws a new set.
            </p>
          </div>
          {best?.passed && (
            <Badge variant="outline" className="gap-1 border-success/30 bg-success/10 text-success">
              <TrophyIcon className="size-3" />
              Passed with {Math.round(best.score ?? 0)}%
            </Badge>
          )}
        </div>
        {last && (
          <div className={cn("flex flex-wrap items-center gap-3 rounded-lg px-4 py-3", last.passed ? "bg-success/10" : "bg-destructive/5")}>
            <span className={cn("text-3xl font-semibold tabular-nums", last.passed ? "text-success" : "text-destructive")}>{Math.round(last.score ?? 0)}%</span>
            <span className="text-sm">
              <span className="block font-medium">{last.passed ? "Passed" : "Not passed yet"}</span>
              <span className="text-muted-foreground">
                {last.correct} of {last.questions.length} correct, pass mark {exam.passPercent}%
              </span>
            </span>
            <Button variant="outline" size="sm" className="ms-auto" onClick={() => setReviewing(reviewing === last.id ? null : last.id)}>
              {reviewing === last.id ? "Hide review" : "Review answers"}
            </Button>
          </div>
        )}
        <div className="flex flex-wrap gap-2">
          <Button onClick={() => progress.saveAttempt(examId, newAttempt(exam))}>
            {finished.length ? <RotateCcwIcon /> : <ClockIcon />}
            {finished.length ? "Take it again" : "Start the theory part"}
          </Button>
        </div>
        {finished.length > 1 && (
          <div className="flex flex-wrap gap-1.5 text-xs text-muted-foreground">
            Attempts:
            {finished.map((a) => (
              <button
                key={a.id}
                type="button"
                onClick={() => setReviewing(a.id)}
                className={cn("rounded px-1.5 tabular-nums hover:bg-accent", a.passed ? "text-success" : "")}
              >
                {Math.round(a.score ?? 0)}%
              </button>
            ))}
          </div>
        )}
      </div>
      {shown && <Review exam={exam} attempt={shown} />}
    </section>
  )
}
