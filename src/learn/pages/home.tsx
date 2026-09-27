import { ArrowRightIcon, BookOpenTextIcon, CloudIcon, FileCheck2Icon, TerminalSquareIcon } from "lucide-react"

import { Badge } from "@/ui/badge"
import { Button } from "@/ui/button"
import { Card, CardContent, CardDescription, CardFooter, CardHeader, CardTitle } from "@/ui/card"
import { courses, flatLessons } from "../content"
import { useProgress } from "../engine/progress"
import type { Course } from "../engine/types"
import { StatusDot, useSandbox } from "../components/sandbox-status"
import { ProgressRing, useCourseProgress } from "../components/status"

/** the lesson to continue with: the last visited one if unfinished, else the first unfinished */
export function useContinue(course: Course) {
  return useProgress((s) => {
    const all = flatLessons(course)
    const last = all.find((l) => l.key === s.last && !s.lessons[l.key]?.completed)
    const next = last ?? all.find((l) => !s.lessons[l.key]?.completed)
    return next ? { href: `#/learn/${course.id}/${next.module.id}/${next.lesson.id}`, title: next.lesson.title, started: !!s.lessons[next.key] } : null
  })
}

function CourseCard({ course }: { course: Course }) {
  const p = useCourseProgress(course)
  const next = useContinue(course)
  const minutes = course.modules.flatMap((m) => m.lessons).reduce((a, l) => a + (l.minutes ?? 0), 0)
  return (
    <Card className="gap-5">
      <CardHeader>
        <div className="flex items-start gap-4">
          <div className="min-w-0 flex-1">
            <div className="mb-2 flex flex-wrap gap-1.5">
              <Badge variant="secondary" size="sm">
                {course.level}
              </Badge>
              <Badge variant="outline" size="sm">
                {course.modules.length} modules
              </Badge>
            </div>
            <CardTitle className="text-xl">{course.title}</CardTitle>
            <CardDescription className="mt-2 leading-6">{course.tagline}</CardDescription>
          </div>
          <ProgressRing value={p.ready ? p.done / p.ready : 0} size={52} stroke={4.5}>
            {p.ready ? Math.round((p.done / p.ready) * 100) : 0}%
          </ProgressRing>
        </div>
      </CardHeader>
      <CardContent className="grid grid-cols-3 gap-3 text-sm">
        <div className="rounded-lg bg-muted/60 px-3 py-2">
          <div className="font-semibold tabular-nums">
            {p.done}/{p.ready}
          </div>
          <div className="text-xs text-muted-foreground">lessons done</div>
        </div>
        <div className="rounded-lg bg-muted/60 px-3 py-2">
          <div className="font-semibold tabular-nums">{p.total}</div>
          <div className="text-xs text-muted-foreground">lessons planned</div>
        </div>
        <div className="rounded-lg bg-muted/60 px-3 py-2">
          <div className="font-semibold tabular-nums">~{Math.max(1, Math.round(minutes / 60))} h</div>
          <div className="text-xs text-muted-foreground">ready to study</div>
        </div>
      </CardContent>
      <CardFooter className="flex-wrap justify-start gap-2">
        {next && (
          <Button asChild>
            <a href={next.href}>
              {next.started ? "Continue" : p.done ? "Next lesson" : "Start the course"}
              <ArrowRightIcon />
            </a>
          </Button>
        )}
        <Button variant="outline" asChild>
          <a href={`#/learn/${course.id}`}>Course outline</a>
        </Button>
        {next && <span className="basis-full text-xs text-muted-foreground">Up next: {next.title}</span>}
      </CardFooter>
    </Card>
  )
}

const STEPS = [
  { icon: BookOpenTextIcon, title: "Read one idea at a time", text: "Short lessons built on the official docs, with diagrams and real terminal output." },
  { icon: TerminalSquareIcon, title: "Do it in a real sandbox", text: "A private Docker host on your machine. Tasks are checked by inspecting what you actually did." },
  { icon: FileCheck2Icon, title: "Prove it in the exam", text: "Each module ends with a timed theory part and a practical part graded in the sandbox." },
]

export function HomePage() {
  const sb = useSandbox()
  return (
    <div className="mx-auto flex w-full max-w-5xl flex-col gap-10 px-5 py-10 md:px-8">
      <section className="flex flex-col gap-4">
        <Badge variant="outline" size="sm" className="gap-1.5">
          <StatusDot tone={sb.tone} />
          {sb.label}
        </Badge>
        <h1 className="max-w-2xl text-3xl font-semibold tracking-tight text-balance md:text-4xl">Learn infrastructure by running it.</h1>
        <p className="max-w-2xl text-base leading-7 text-muted-foreground">
          Lessons that teach from zero, a terminal wired to a sandbox on your own machine, and exams that check what you really did. When you are done, the sandbox is wiped clean.
        </p>
      </section>

      <section className="grid gap-4 lg:grid-cols-[1.4fr_1fr]">
        {courses.map((c) => (
          <CourseCard key={c.id} course={c} />
        ))}
        <Card className="gap-4">
          <CardHeader>
            <CardTitle className="flex items-center gap-2">
              <TerminalSquareIcon className="size-4" />
              Your sandbox
            </CardTitle>
            <CardDescription className="leading-6">{sb.ready ? sb.detail : "Tasks and exams run in a Docker-in-Docker sandbox that the runner starts on your machine."}</CardDescription>
          </CardHeader>
          <CardContent className="flex items-center gap-2 text-sm">
            <StatusDot tone={sb.tone} />
            <span className="font-medium">{sb.label}</span>
          </CardContent>
          <CardFooter className="mt-auto">
            <Button variant={sb.ready ? "outline" : "default"} asChild>
              <a href="#/sandbox">{sb.ready ? "Open the sandbox" : "Set it up"}</a>
            </Button>
          </CardFooter>
        </Card>
      </section>

      <section className="grid gap-4 md:grid-cols-3">
        {STEPS.map((s, i) => (
          <div key={s.title} className="flex flex-col gap-2 rounded-xl border p-5">
            <div className="flex items-center gap-2 text-sm text-muted-foreground">
              <span className="flex size-6 items-center justify-center rounded-full bg-muted text-xs font-semibold text-foreground tabular-nums">{i + 1}</span>
              <s.icon className="size-4" />
            </div>
            <h3 className="font-semibold">{s.title}</h3>
            <p className="text-sm leading-6 text-muted-foreground">{s.text}</p>
          </div>
        ))}
      </section>

      <a href="#/sim/overview" className="group flex items-center gap-4 rounded-xl border bg-card p-5 transition-colors hover:bg-accent/50">
        <span className="flex size-10 items-center justify-center rounded-lg bg-muted">
          <CloudIcon className="size-5" />
        </span>
        <span className="min-w-0 flex-1">
          <span className="block font-semibold">Cloud simulator</span>
          <span className="block text-sm text-muted-foreground">Load balancers, rollouts, autoscaling and zone failures in a live cluster you can break on purpose.</span>
        </span>
        <ArrowRightIcon className="size-4 text-muted-foreground transition-transform group-hover:translate-x-0.5" />
      </a>
    </div>
  )
}
