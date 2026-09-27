import { ArrowLeftIcon, ArrowRightIcon, CheckCircle2Icon, CircleXIcon, ClockIcon, FileCheck2Icon, FlagIcon, Loader2Icon, RotateCcwIcon, TimerIcon, TrophyIcon, WrenchIcon } from "lucide-react"
import { useEffect, useMemo, useState } from "react"

import { cn } from "@/lib/utils"
import { Badge } from "@/ui/badge"
import { Button } from "@/ui/button"
import { Skeleton } from "@/ui/skeleton"
import { examKey, getCourse, moduleNumber, useExam } from "../content"
import { gradeCommand, gradeQuiz, seededOrder } from "../engine/grading"
import { bestAttempt, type ExamAttempt, progress, useProgress } from "../engine/progress"
import { runner } from "../engine/runner-client"
import type { CommandItem, Course, Exam, Module, QuizItem } from "../engine/types"
import { Confirm } from "../components/confirm"
import { InlineMarkdown, Markdown } from "../components/markdown"
import { OptionList } from "../components/quiz"
import { useSandbox } from "../components/sandbox-status"
import { TaskBlock } from "../components/task"
import { NotFound } from "./not-found"

type Q = QuizItem | CommandItem

function newAttempt(exam: Exam): ExamAttempt {
  const id = `${Date.now().toString(36)}${Math.random().toString(36).slice(2, 6)}`
  const n = exam.draw > 0 ? Math.min(exam.draw, exam.questions.length) : exam.questions.length
  const picked = seededOrder(exam.questions.length, id).slice(0, n)
  const questions = picked.map((i) => exam.questions[i].id)
  const orders: Record<string, number[]> = {}
  for (const q of exam.questions) if (q.kind === "quiz" && questions.includes(q.id)) orders[q.id] = q.shuffle ? seededOrder(q.options.length, id + q.id) : q.options.map((_, i) => i)
  const now = Date.now()
  return { id, started: now, deadline: now + exam.minutes * 60_000, questions, orders, answers: {} }
}

function isCorrect(q: Q, a: number[] | string | undefined) {
  if (a === undefined) return false
  return q.kind === "quiz" ? gradeQuiz(q, a as number[]) : gradeCommand(q, a as string)
}

function finish(exam: Exam, key: string, a: ExamAttempt) {
  const byId = new Map(exam.questions.map((q) => [q.id, q]))
  const correct = a.questions.filter((id) => isCorrect(byId.get(id)!, a.answers[id])).length
  const score = (correct / a.questions.length) * 100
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
  const byId = useMemo(() => new Map(exam.questions.map((q) => [q.id, q])), [exam])
  const left = attempt.deadline - now
  const q = byId.get(attempt.questions[i])!
  const a = attempt.answers[q.id]
  const unanswered = attempt.questions.filter((id) => !answered(attempt.answers[id])).length

  useEffect(() => {
    if (left <= 0) finish(exam, examId, attempt)
  }, [left, exam, examId, attempt])

  const setAnswer = (v: number[] | string) => progress.saveAttempt(examId, { ...attempt, answers: { ...attempt.answers, [q.id]: v } })

  return (
    <section className="flex flex-col gap-5 rounded-xl border bg-card p-5">
      <div className="flex flex-wrap items-center gap-3">
        <span className="text-sm font-semibold">
          Question {i + 1} of {attempt.questions.length}
        </span>
        <span className={cn("ms-auto inline-flex items-center gap-1.5 rounded-md border px-2 py-1 font-mono text-sm tabular-nums", left < 120_000 && "border-warning/50 text-warning")}>
          <TimerIcon className="size-3.5" />
          {clock(left)}
        </span>
      </div>
      <div className="flex flex-wrap gap-1.5" role="navigation" aria-label="Questions">
        {attempt.questions.map((id, n) => (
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
      </div>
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
        {i < attempt.questions.length - 1 ? (
          <Button variant="outline" onClick={() => setI(i + 1)}>
            Next
            <ArrowRightIcon />
          </Button>
        ) : null}
        <Confirm
          title="Submit your answers?"
          description={unanswered ? `${unanswered} question${unanswered === 1 ? " is" : "s are"} still unanswered and will count as wrong.` : "You answered every question. You cannot change answers after submitting."}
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
  const byId = new Map(exam.questions.map((q) => [q.id, q]))
  return (
    <ol className="flex flex-col gap-3">
      {attempt.questions.map((id, n) => {
        const q = byId.get(id)
        if (!q) return null
        const a = attempt.answers[id]
        const ok = isCorrect(q, a)
        return (
          <li key={id} className={cn("flex flex-col gap-3 rounded-xl border p-4", ok ? "border-success/25" : "border-destructive/25")}>
            <div className="flex items-start gap-2">
              {ok ? <CheckCircle2Icon className="mt-1 size-4 shrink-0 text-success" /> : <CircleXIcon className="mt-1 size-4 shrink-0 text-destructive" />}
              <InlineMarkdown className="leading-7 font-medium">{`${n + 1}. ${q.question}`}</InlineMarkdown>
            </div>
            {q.kind === "quiz" ? (
              <OptionList item={q} order={attempt.orders[id] ?? q.options.map((_, i) => i)} selected={(a as number[]) ?? []} onToggle={() => {}} reveal="all" disabled />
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

function Theory({ exam, examId }: { exam: Exam; examId: string }) {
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
              <button key={a.id} type="button" onClick={() => setReviewing(a.id)} className={cn("rounded px-1.5 tabular-nums hover:bg-accent", a.passed ? "text-success" : "")}>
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

function Practical({ exam, examId }: { exam: Exam; examId: string }) {
  const sb = useSandbox()
  const state = useProgress((s) => s.exams[examId])
  const [started, setStarted] = useState(false)
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState("")
  const tasks = exam.practical.tasks
  const passed = tasks.filter((t) => state?.practical[t.id]?.ok).length
  if (!tasks.length) return null

  const start = async () => {
    setBusy(true)
    setErr("")
    try {
      await runner.reset("soft")
      if (exam.practical.setup) {
        const r = await runner.exec(exam.practical.setup, 120_000)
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
              {tasks.length} tasks in your sandbox, graded only by their checks. No hints and no solutions. {exam.practical.intro}
            </p>
          </div>
          <Badge variant="outline" className={cn("tabular-nums", passed === tasks.length && "border-success/30 bg-success/10 text-success")}>
            {passed}/{tasks.length} passed
          </Badge>
        </div>
        {!started && (
          <div className="flex flex-wrap items-center gap-3">
            <Button onClick={start} disabled={!sb.ready || busy}>
              {busy ? <Loader2Icon className="animate-spin" /> : <WrenchIcon />}
              Reset the sandbox and start
            </Button>
            <Button variant="ghost" className="text-muted-foreground" onClick={() => setStarted(true)}>
              Show the tasks without resetting
            </Button>
            {!sb.ready && (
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
          <TaskBlock
            key={t.id}
            item={t}
            exam
            state={state?.practical[t.id]}
            onResult={(r) =>
              progress.recordPractical(
                examId,
                t.id,
                r.ok,
                tasks.map((x) => x.id),
              )
            }
          />
        ))}
    </section>
  )
}

function ExamView({ course, module, exam }: { course: Course; module: Module; exam: Exam }) {
  const key = examKey(course.id, module.id)
  const state = useProgress((s) => s.exams[key])
  const theoryOk = !!(state && bestAttempt(state)?.passed)
  const practicalOk = exam.practical.tasks.length === 0 || !!state?.practicalPassedAt
  return (
    <div className="mx-auto flex w-full max-w-3xl flex-col gap-6 px-5 py-10 md:px-8">
      <header className="flex flex-col gap-3">
        <a href={`#/learn/${course.id}/${module.id}`} className="text-xs font-medium text-muted-foreground hover:text-foreground">
          Module {moduleNumber(course, module.id)} · {module.title}
        </a>
        <h1 className="text-3xl font-semibold tracking-tight">{exam.title}</h1>
        {exam.intro && <Markdown className="text-muted-foreground">{exam.intro}</Markdown>}
        {theoryOk && practicalOk && (
          <div className="flex items-center gap-3 rounded-xl border border-success/30 bg-success/10 px-4 py-3 animate-in fade-in-0">
            <TrophyIcon className="size-5 text-success" />
            <span className="text-sm">
              <span className="font-semibold">Module passed.</span> You passed both parts of the exam.
            </span>
          </div>
        )}
      </header>
      <Theory exam={exam} examId={key} />
      <Practical exam={exam} examId={key} />
    </div>
  )
}

export function ExamPage({ courseId, moduleId }: { courseId: string; moduleId: string }) {
  const course = getCourse(courseId)
  const module = course?.modules.find((m) => m.id === moduleId)
  const state = useExam(examKey(courseId, moduleId))
  if (!course || !module) return <NotFound />
  if (state.status === "loading")
    return (
      <div className="mx-auto flex w-full max-w-3xl flex-col gap-4 px-5 py-10">
        <Skeleton className="h-9 w-1/2" />
        <Skeleton className="h-40 w-full" />
      </div>
    )
  if (state.status !== "ready") return <NotFound title="No exam yet" text="This module does not have an exam yet." />
  return <ExamView course={course} module={module} exam={state.data} />
}
