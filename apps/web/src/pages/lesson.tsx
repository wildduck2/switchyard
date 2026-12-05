import {
  ArrowLeftIcon,
  ArrowRightIcon,
  CheckCircle2Icon,
  CircleHelpIcon,
  ClockIcon,
  CodeIcon,
  FileCheck2Icon,
  ListChecksIcon,
  LockIcon,
  type LucideIcon,
  RotateCcwIcon,
  SquareTerminalIcon,
  TargetIcon,
} from "lucide-react"
import { useEffect, useMemo, useRef } from "react"

import { cn } from "@/lib/utils"
import { Badge } from "@/ui/badge"
import { Button } from "@/ui/button"
import { Skeleton } from "@/ui/skeleton"
import { flatLessons, getCourse, isGradable, lessonKey, moduleNumber, useLesson } from "@/content"
import { Locked } from "@/blocks/locked"
import { useLessonLocked } from "@/progress/gating"
import { progress, useProgress } from "@/progress/store"
import type { Course, Gradable, Lesson, LessonRef, Module } from "@switchyard/kit/types"
import { Blocks } from "@/blocks/blocks"
import { Confirm } from "@/blocks/confirm"
import { InlineMarkdown } from "@/blocks/markdown"
import { HighlightsContext } from "@/blocks/highlight"
import { ModuleLinksContext } from "@/blocks/module-links"
import { LessonResources } from "@/blocks/resources"
import { SandboxGate } from "@/sandbox/sandbox-gate"
import { StudyHighlightsContext } from "@/study/highlights/context"
import { HighlightLayer } from "@/study/highlights/highlight-layer"
import { type Highlight, useStudy } from "@/study/store"
import { TableOfContents } from "@/app/toc"
import { NotFound } from "./not-found"
import { PAGE } from "@/blocks/page"

// a stable empty list so a lesson with no highlights keeps the same context value across renders
const NO_HIGHLIGHTS: Highlight[] = []

const KIND_LABEL: Record<Gradable["kind"], string> = { quiz: "question", command: "command", task: "task", exercise: "exercise", checklist: "checklist" }
const KIND_ICON: Record<Gradable["kind"], LucideIcon> = {
  quiz: CircleHelpIcon,
  command: SquareTerminalIcon,
  task: TargetIcon,
  exercise: CodeIcon,
  checklist: ListChecksIcon,
}

function Outcome({ lessonKey: key, items, next, exam }: { lessonKey: string; items: Gradable[]; next?: { href: string; title: string }; exam?: string }) {
  const s = useProgress((st) => st.lessons[key])
  const done = items.filter((i) => s?.items[i.id]?.ok || s?.items[i.id]?.skipped)
  const left = items.filter((i) => !(s?.items[i.id]?.ok || s?.items[i.id]?.skipped))
  const complete = !!s?.completed
  return (
    <section className={cn("flex flex-col gap-4 rounded-xl border p-5", complete ? "border-success/30 bg-success/5" : "bg-card")}>
      <div className="flex items-start gap-3">
        {complete ? <CheckCircle2Icon className="mt-0.5 size-5 text-success" /> : <TargetIcon className="mt-0.5 size-5 text-muted-foreground" />}
        <div className="min-w-0 flex-1">
          <h2 className="font-semibold">{complete ? "Lesson complete" : items.length ? "Finish the lesson" : "Done reading?"}</h2>
          <p className="text-sm text-muted-foreground">
            {complete
              ? "Nice work. Everything here is saved in this browser."
              : items.length
                ? `${done.length} of ${items.length} done. The lesson completes when every question and task passes.`
                : "Mark it complete to move on."}
          </p>
        </div>
      </div>
      {!complete && left.length > 0 && (
        <ul className="flex flex-col gap-1 text-sm">
          {left.map((i) => (
            <li key={i.id}>
              <a
                href={`#item-${i.id}`}
                onClick={(e) => {
                  e.preventDefault()
                  document.getElementById(`item-${i.id}`)?.scrollIntoView({ behavior: "smooth", block: "start" })
                }}
                className="text-muted-foreground underline-offset-4 hover:text-foreground hover:underline"
              >
                {"title" in i ? i.title : `A ${KIND_LABEL[i.kind]}`}
              </a>
            </li>
          ))}
        </ul>
      )}
      <div className="flex flex-wrap gap-2">
        {!complete && !items.length && (
          <Button onClick={() => progress.complete(key)}>
            <CheckCircle2Icon />
            Mark as complete
          </Button>
        )}
        {next &&
          (complete ? (
            <Button asChild>
              <a href={next.href}>
                {next.title}
                <ArrowRightIcon />
              </a>
            </Button>
          ) : (
            // the next lesson is shut until this one is finished, so the button that goes there says
            // so rather than leading to a locked page
            <Button variant="outline" disabled title="Finish this lesson to open the next one">
              <LockIcon />
              {next.title}
            </Button>
          ))}
        {!next &&
          exam &&
          (complete ? (
            <Button asChild>
              <a href={exam}>
                <FileCheck2Icon />
                Take the module exam
              </a>
            </Button>
          ) : (
            <Button variant="outline" disabled title="Finish this lesson to open the exam">
              <LockIcon />
              Take the module exam
            </Button>
          ))}
        {(s?.completed || Object.keys(s?.items ?? {}).length > 0) && (
          <Confirm
            title="Start this lesson over?"
            description="Clears your answers and task results for this lesson. Your sandbox is not touched."
            action="Start over"
            onConfirm={() => progress.resetLesson(key)}
          >
            <Button variant="ghost" className="ms-auto text-muted-foreground">
              <RotateCcwIcon />
              Start over
            </Button>
          </Confirm>
        )}
      </div>
    </section>
  )
}

/** optional items never hold a lesson back */
const required = (items: Gradable[]) => items.filter((i) => !("optional" in i && i.optional))

function LessonView({ course, module, entry, lesson }: { course: Course; module: Module; entry: LessonRef; lesson: Lesson }) {
  const key = lessonKey(course.id, module.id, lesson.id)
  const marks = useStudy((s) => s.highlights[key] ?? NO_HIGHLIGHTS)
  // a commented highlight is flagged so the painter can mark it; memoised so the prose repaints only when a highlight changes
  const anchors = useMemo(() => marks.map((h) => ({ ...h, noted: !!h.note })), [marks])
  const items = useMemo(() => lesson.blocks.filter(isGradable), [lesson])
  const needed = useMemo(() => required(items), [items])
  const all = flatLessons(course)
  const idx = all.findIndex((l) => l.key === key)
  const prev = all[idx - 1]
  const next = all[idx + 1]
  // numbered like the course outline, which counts lessons still to come
  const pos = module.lessons.findIndex((l) => l.id === lesson.id) + 1
  const counts: Record<string, number> = {}
  for (const i of items) counts[i.kind] = (counts[i.kind] ?? 0) + 1

  useEffect(() => progress.visit(key), [key])
  const body = useRef<HTMLElement>(null)
  const links = useMemo(() => ({ course: course.id, modules: course.modules.map((m) => m.id) }), [course])

  const nextOpen = useLessonLocked(course, next?.module.id ?? "", next?.lesson.id ?? "") === false && !!next
  const nextLink =
    next && next.module.id === module.id
      ? { href: `#/learn/${course.id}/${next.module.id}/${next.lesson.id}`, title: `Next: ${next.lesson.title}` }
      : next && !module.hasExam
        ? { href: `#/learn/${course.id}/${next.module.id}/${next.lesson.id}`, title: `Next module: ${next.module.title}` }
        : undefined

  return (
    // the page's headings sit beside it once the column is wide enough for both
    <div className="@container">
      <div className={cn(PAGE, "flex gap-8 py-10")}>
        <article ref={body} className="flex min-w-0 flex-1 flex-col gap-8">
          <StudyHighlightsContext value={anchors}>
            <HighlightsContext value={lesson.highlights ?? null}>
              <ModuleLinksContext value={links}>
                <SandboxGate req={entry.sandbox}>
                  <header className="flex flex-col gap-4">
                    <div className="flex flex-wrap items-center gap-2 text-sm text-muted-foreground">
                      {/* from md up the crumbs name the module */}
                      <a href={`#/learn/${course.id}/${module.id}`} className="font-medium hover:text-foreground md:hidden">
                        Module {moduleNumber(course, module.id)} · {module.title}
                      </a>
                      <span className="md:hidden">·</span>
                      <span>
                        Lesson {pos} of {module.lessons.length}
                      </span>
                    </div>
                    <h1 className="scroll-m-20 text-2xl font-bold tracking-tight text-balance sm:text-3xl">{lesson.title}</h1>
                    {lesson.summary && <InlineMarkdown className="block text-base text-muted-foreground">{lesson.summary}</InlineMarkdown>}
                    <div className="flex flex-wrap gap-2">
                      <Badge variant="secondary">
                        <ClockIcon />
                        {lesson.minutes} min
                      </Badge>
                      {Object.entries(counts).map(([k, n]) => {
                        const Icon = KIND_ICON[k as Gradable["kind"]]
                        return (
                          <Badge key={k} variant="secondary">
                            <Icon />
                            {n} {KIND_LABEL[k as Gradable["kind"]]}
                            {n > 1 ? "s" : ""}
                          </Badge>
                        )
                      })}
                    </div>
                    {lesson.objectives.length > 0 && (
                      <div className="rounded-xl border bg-muted/30 px-5 py-4">
                        <p className="mb-2 text-xs font-semibold tracking-wide text-muted-foreground uppercase">You will be able to</p>
                        <ul className="flex flex-col gap-1.5 text-sm">
                          {lesson.objectives.map((o, i) => (
                            <li key={i} className="flex gap-2">
                              <CheckCircle2Icon className="mt-0.5 size-4 shrink-0 text-muted-foreground" />
                              <InlineMarkdown>{o}</InlineMarkdown>
                            </li>
                          ))}
                        </ul>
                      </div>
                    )}
                  </header>

                  <div className="flex flex-col">
                    <Blocks
                      blocks={lesson.blocks}
                      lessonKey={key}
                      onItem={() =>
                        progress.settle(
                          key,
                          needed.map((i) => i.id),
                        )
                      }
                    />
                  </div>

                  <LessonResources sources={lesson.sources} resources={lesson.resources} moduleHref={`#/learn/${course.id}/resources?module=${module.id}`} />

                  <Outcome lessonKey={key} items={needed} next={nextLink} exam={module.hasExam ? `#/learn/${course.id}/${module.id}/exam` : undefined} />

                  <nav className="grid grid-cols-2 gap-3 text-sm">
                    {prev ? (
                      <a
                        href={`#/learn/${course.id}/${prev.module.id}/${prev.lesson.id}`}
                        rel="prev"
                        className="flex flex-col gap-0.5 rounded-lg border px-4 py-3 transition-colors hover:bg-accent/50"
                      >
                        <span className="inline-flex items-center gap-1 text-xs text-muted-foreground">
                          <ArrowLeftIcon className="size-3" /> Previous
                        </span>
                        <span className="truncate font-medium">{prev.lesson.title}</span>
                      </a>
                    ) : (
                      <span />
                    )}
                    {next &&
                      (nextOpen ? (
                        <a
                          href={`#/learn/${course.id}/${next.module.id}/${next.lesson.id}`}
                          rel="next"
                          className="flex flex-col items-end gap-0.5 rounded-lg border px-4 py-3 text-end transition-colors hover:bg-accent/50"
                        >
                          <span className="inline-flex items-center gap-1 text-xs text-muted-foreground">
                            Next <ArrowRightIcon className="size-3" />
                          </span>
                          <span className="max-w-full truncate font-medium">{next.lesson.title}</span>
                        </a>
                      ) : (
                        <span
                          className="flex flex-col items-end gap-0.5 rounded-lg border border-dashed px-4 py-3 text-end text-muted-foreground"
                          title="Finish this lesson to open the next one"
                        >
                          <span className="inline-flex items-center gap-1 text-xs">
                            Next <LockIcon className="size-3" />
                          </span>
                          <span className="max-w-full truncate font-medium">{next.lesson.title}</span>
                        </span>
                      ))}
                  </nav>
                </SandboxGate>
              </ModuleLinksContext>
            </HighlightsContext>
            <HighlightLayer container={body} lessonKey={key} />
          </StudyHighlightsContext>
        </article>
        <aside aria-label="On this page" className="hidden w-56 shrink-0 text-sm @min-[60rem]:block">
          <TableOfContents root={body} />
        </aside>
      </div>
    </div>
  )
}

export function LessonPage({ courseId, moduleId, lessonId }: { courseId: string; moduleId: string; lessonId: string }) {
  const course = getCourse(courseId)
  const module = course?.modules.find((m) => m.id === moduleId)
  const ref = module?.lessons.find((l) => l.id === lessonId)
  const state = useLesson(lessonKey(courseId, moduleId, lessonId))
  const locked = useLessonLocked(course, moduleId, lessonId)
  if (!course || !module || !ref) return <NotFound />
  if (locked)
    return (
      <Locked
        course={course}
        title={ref.title}
        reason="Lessons open one at a time, so that each one can rely on the one before it. Finish the lesson you are on and this will open."
      />
    )
  if (!ref.ready)
    return (
      <NotFound
        title={ref.title}
        text={`This lesson is still being written. It will teach you to ${ref.objective.charAt(0).toLowerCase()}${ref.objective.slice(1)}`}
      />
    )
  if (state.status === "loading")
    return (
      <div className={cn(PAGE, "flex flex-col gap-4 py-10")}>
        <Skeleton className="h-4 w-48" />
        <Skeleton className="h-9 w-3/4" />
        <Skeleton className="h-4 w-full" />
        <Skeleton className="h-4 w-5/6" />
        <Skeleton className="mt-6 h-40 w-full" />
      </div>
    )
  if (state.status !== "ready")
    return <NotFound title="Could not load the lesson" text={state.status === "error" ? state.error : "The lesson file is missing."} />
  return <LessonView course={course} module={module} entry={ref} lesson={state.data} />
}
