import { CheckIcon, LockIcon } from "lucide-react"

import { cn } from "@/lib/utils"
import { courses, examKey, lessonKey } from "@/content"
import { bestAttempt, examPassed, useProgress } from "@/progress/store"
import type { Course, Module } from "@switchyard/kit/types"

type LessonStatus = "done" | "started" | "todo" | "planned"

export function useLessonStatus(key: string, ready = true): LessonStatus {
  return useProgress((s) => {
    if (!ready) return "planned"
    const l = s.lessons[key]
    if (l?.completed) return "done"
    if (l && (Object.keys(l.items).length || s.last === key)) return "started"
    return "todo"
  })
}

export function StatusIcon({ status, className }: { status: LessonStatus; className?: string }) {
  if (status === "done")
    return (
      <span className={cn("flex size-4 shrink-0 items-center justify-center rounded-full bg-success text-white", className)}>
        <CheckIcon className="size-2.5 stroke-3" />
      </span>
    )
  if (status === "started")
    return (
      <span className={cn("relative flex size-4 shrink-0 items-center justify-center rounded-full border-[1.5px] border-foreground/60", className)}>
        <span className="size-1.5 rounded-full bg-foreground/70" />
      </span>
    )
  if (status === "planned") return <LockIcon className={cn("size-3.5 shrink-0 text-muted-foreground/60", className)} />
  return <span className={cn("size-4 shrink-0 rounded-full border-[1.5px] border-muted-foreground/40", className)} />
}

export function useModuleProgress(course: Course, m: Module) {
  return useProgress((s) => {
    const ready = m.lessons.filter((l) => l.ready)
    const done = ready.filter((l) => s.lessons[lessonKey(course.id, m.id, l.id)]?.completed).length
    const e = s.exams[examKey(course.id, m.id)]
    return {
      ready: ready.length,
      done,
      examPassed: e ? examPassed(e, true) : false,
      examScore: e ? (bestAttempt(e)?.score ?? null) : null,
    }
  })
}

/** the courses on your shelf, in catalog order */
export function useEnrolledCourses() {
  return useProgress((s) => courses.filter((c) => !!s.enrolled[c.id]))
}

export function useCourseProgress(course: Course) {
  return useProgress((s) => {
    let ready = 0
    let done = 0
    for (const m of course.modules)
      for (const l of m.lessons)
        if (l.ready) {
          ready++
          if (s.lessons[lessonKey(course.id, m.id, l.id)]?.completed) done++
        }
    return { ready, done, total: course.modules.reduce((a, m) => a + m.lessons.length, 0) }
  })
}

/** a thin bar for "n of m done" */
export function ProgressBar({ value, label, className }: { value: number; label: string; className?: string }) {
  const v = Math.max(0, Math.min(1, value))
  return (
    <div
      role="progressbar"
      aria-label={label}
      aria-valuemin={0}
      aria-valuemax={100}
      aria-valuenow={Math.round(v * 100)}
      className={cn("h-1.5 w-full overflow-hidden rounded-full bg-muted", className)}
    >
      <div className="h-full rounded-full bg-success transition-[width] duration-700 ease-out" style={{ width: `${v * 100}%` }} />
    </div>
  )
}

/** "76 lessons", or "60 of 76 lessons ready" while some are still being written */
export function lessonCount(ready: number, total: number) {
  return ready === total ? `${total} lesson${total === 1 ? "" : "s"}` : `${ready} of ${total} lessons ready`
}

export function ProgressRing({
  value,
  size = 36,
  stroke = 3.5,
  className,
  children,
}: {
  value: number
  size?: number
  stroke?: number
  className?: string
  children?: React.ReactNode
}) {
  const r = (size - stroke) / 2
  const c = 2 * Math.PI * r
  return (
    <span className={cn("relative inline-flex shrink-0 items-center justify-center", className)} style={{ width: size, height: size }}>
      <svg width={size} height={size} className="-rotate-90" aria-hidden="true">
        <circle cx={size / 2} cy={size / 2} r={r} fill="none" strokeWidth={stroke} className="stroke-muted" />
        <circle
          cx={size / 2}
          cy={size / 2}
          r={r}
          fill="none"
          strokeWidth={stroke}
          strokeLinecap="round"
          className="stroke-success transition-[stroke-dashoffset] duration-700 ease-out"
          strokeDasharray={c}
          strokeDashoffset={c * (1 - Math.max(0, Math.min(1, value)))}
        />
      </svg>
      {children && <span className="absolute inset-0 flex items-center justify-center text-xs font-semibold tabular-nums">{children}</span>}
    </span>
  )
}
