import { TrophyIcon } from "lucide-react"

import { Skeleton } from "@/ui/skeleton"
import { examKey, getCourse, moduleNumber, useExam } from "@/content"
import { bestAttempt, useProgress } from "@/progress/store"
import type { Course, Exam, Module } from "@switchyard/kit/types"
import { HighlightsContext } from "@/blocks/highlight"
import { Locked } from "@/blocks/locked"
import { Markdown } from "@/blocks/markdown"
import { useLessonsLeft } from "@/progress/gating"
import { SandboxGate } from "@/sandbox/sandbox-gate"
import { Practical, practicalIds } from "./exam-practical"
import { Theory } from "./exam-theory"
import { NotFound } from "./not-found"
import { PAGE } from "@/blocks/page"
import { cn } from "@/lib/utils"

function ExamView({ course, module, exam }: { course: Course; module: Module; exam: Exam }) {
  const key = examKey(course.id, module.id)
  const state = useProgress((s) => s.exams[key])
  const theoryOk = !!(state && bestAttempt(state)?.passed)
  const practicalOk = practicalIds(exam).length === 0 || !!state?.practicalPassedAt
  return (
    <HighlightsContext value={exam.highlights ?? null}>
      <div className={cn(PAGE, "flex flex-col gap-6 py-10")}>
        <SandboxGate req={module.sandbox}>
          <header className="flex flex-col gap-3">
            {/* from md up the crumbs name the module */}
            <a href={`#/learn/${course.id}/${module.id}`} className="text-xs font-medium text-muted-foreground hover:text-foreground md:hidden">
              Module {moduleNumber(course, module.id)} · {module.title}
            </a>
            <h1 className="text-3xl font-semibold tracking-tight">{exam.title}</h1>
            {exam.intro && <Markdown className="text-muted-foreground">{exam.intro}</Markdown>}
            {!(theoryOk && practicalOk) && (
              <p className="text-sm text-muted-foreground">Pass both parts to pass the module. You can retake either part as often as you like.</p>
            )}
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
        </SandboxGate>
      </div>
    </HighlightsContext>
  )
}

export function ExamPage({ courseId, moduleId }: { courseId: string; moduleId: string }) {
  const course = getCourse(courseId)
  const module = course?.modules.find((m) => m.id === moduleId)
  const state = useExam(examKey(courseId, moduleId))
  const left = useLessonsLeft(course, module)
  if (!course || !module) return <NotFound />
  if (left > 0)
    return (
      <Locked
        course={course}
        title={`${module.title} exam`}
        reason={`This exam asks about the whole module, so it opens once the module's lessons are done. ${left} ${left === 1 ? "lesson is" : "lessons are"} left.`}
      />
    )
  if (state.status === "loading")
    return (
      <div className={cn(PAGE, "flex flex-col gap-4 py-10")}>
        <Skeleton className="h-9 w-1/2" />
        <Skeleton className="h-40 w-full" />
      </div>
    )
  if (state.status !== "ready") return <NotFound title="No exam yet" text="This module does not have an exam yet." />
  return <ExamView course={course} module={module} exam={state.data} />
}
