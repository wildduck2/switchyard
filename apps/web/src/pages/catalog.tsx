import { ArrowRightIcon, CheckIcon, PlusIcon } from "lucide-react"
import { CourseIcon, courseColor } from "@/blocks/course-icon"

import { courses, type FlatLesson, flatLessons } from "@/content"
import { lessonLocked } from "@/progress/gating"
import { progress, useEnrolled, useProgress } from "@/progress/store"
import type { Course } from "@switchyard/kit/types"
import { Badge } from "@/ui/badge"
import { Button } from "@/ui/button"
import { courseHours, LevelBadge } from "@/blocks/course-facts"
import { lessonCount, ProgressBar, useCourseProgress, useEnrolledCourses } from "@/blocks/status"
import { PAGE } from "@/blocks/page"
import { cn } from "@/lib/utils"

/** scroll the course grid into view without touching the hash (an anchor would break the router) */
export function scrollToCourses() {
  document.getElementById("courses")?.scrollIntoView({ behavior: "smooth", block: "start" })
}

/**
 * The lesson to continue with: the last visited one if it is unfinished and open, else the first
 * unfinished one.
 *
 * The lock is why "and open" is in there. Progress saved before lessons opened in order can have
 * last visited a lesson far ahead of the first unfinished one, and this is the card's main button —
 * sending it to a page that says "locked" would be the app's own suggestion failing.
 */
export function useContinue(course: Course) {
  return useProgress((s) => {
    const all = flatLessons(course)
    const open = (l: FlatLesson) => !s.lessons[l.key]?.completed && !lessonLocked(course, l.module.id, l.lesson.id, s)
    const last = all.find((l) => l.key === s.last && open(l))
    const next = last ?? all.find(open)
    return next ? { href: `#/learn/${course.id}/${next.module.id}/${next.lesson.id}`, title: next.lesson.title, started: !!s.lessons[next.key] } : null
  })
}

/**
 * The yellow highlighter under part of the headline. Two hand-drawn strokes, behind the words, so
 * it reads as marker on paper rather than a border. It is the landing's one spot of colour.
 */
function Marker({ children }: { children: React.ReactNode }) {
  return (
    <span className="relative inline-block">
      <span className="relative z-10">{children}</span>
      <svg
        aria-hidden
        className="absolute inset-x-0 bottom-[0.08em] -z-0 h-[0.42em] w-full overflow-visible"
        viewBox="0 0 300 20"
        preserveAspectRatio="none"
        fill="none"
      >
        <path d="M3 11 C 70 4, 150 5, 297 9" stroke="var(--marker)" strokeWidth="10" strokeLinecap="round" opacity="0.92" />
        <path d="M6 16 C 80 11, 170 13, 294 15" stroke="var(--marker)" strokeWidth="5" strokeLinecap="round" opacity="0.7" />
      </svg>
    </span>
  )
}

/** the layered hills that close the hero: three near-black fills with a hairline contour between them */
function Hills() {
  return (
    <div aria-hidden className="pointer-events-none mt-10 w-full md:mt-14">
      <svg aria-hidden className="block h-44 w-full md:h-60" viewBox="0 0 1440 320" preserveAspectRatio="none" fill="none">
        <path fill="var(--hill-1)" d="M0 176 C 240 118, 480 150, 720 132 C 960 114, 1200 152, 1440 120 L1440 320 L0 320 Z" />
        <path fill="var(--hill-2)" d="M0 228 C 300 180, 560 210, 820 194 C 1080 178, 1260 216, 1440 190 L1440 320 L0 320 Z" />
        <path fill="var(--hill-3)" d="M0 268 C 280 240, 520 264, 780 254 C 1040 244, 1240 270, 1440 254 L1440 320 L0 320 Z" />
        <path fill="none" stroke="var(--contour)" strokeWidth="1.5" d="M0 150 C 240 94, 480 126, 720 108 C 960 90, 1200 128, 1440 98" />
        <path fill="none" stroke="var(--contour)" strokeWidth="1.5" d="M0 204 C 300 156, 560 188, 820 172 C 1080 156, 1260 194, 1440 168" />
      </svg>
    </div>
  )
}

/**
 * One course in the catalog: the logo on a tint of its own colour, then the name, what it covers,
 * and the one button that is the whole decision — join, or carry on. The card itself leads to the
 * course page by a link stretched from the title, so the syllabus is a click away without a second
 * link competing with the button.
 */
function CourseCard({ course }: { course: Course }) {
  const p = useCourseProgress(course)
  const next = useContinue(course)
  const enrolled = useEnrolled(course.id)
  const complete = p.ready > 0 && p.done >= p.ready
  return (
    <article
      style={{ "--brand": courseColor(course.icon) } as React.CSSProperties}
      className="group relative flex flex-col overflow-hidden rounded-2xl border bg-card transition-[transform,box-shadow,border-color] duration-200 hover:-translate-y-1 hover:border-[color-mix(in_oklab,var(--brand)_40%,var(--border))] hover:shadow-[0_24px_44px_-30px_color-mix(in_oklab,var(--brand)_70%,transparent)] focus-within:border-[color-mix(in_oklab,var(--brand)_45%,var(--border))]"
    >
      <div className="relative flex h-36 items-center justify-center" style={{ backgroundColor: "color-mix(in oklab, var(--brand) 10%, var(--card))" }}>
        <CourseIcon icon={course.icon} brand className="size-16 transition-transform duration-200 group-hover:scale-110" />
      </div>

      <div className="flex flex-1 flex-col gap-3 p-5">
        <div className="flex flex-col gap-2">
          <h3 className="text-lg font-semibold tracking-tight">
            <a href={`#/learn/${course.id}`} className="before:absolute before:inset-0 before:rounded-2xl focus-visible:outline-none">
              {course.title}
            </a>
          </h3>
          <p className="line-clamp-2 text-sm leading-6 text-muted-foreground">{course.tagline}</p>
        </div>

        <div className="flex flex-wrap items-center gap-1.5">
          <LevelBadge level={course.level} />
          <Badge variant="secondary" size="sm" className="font-normal tabular-nums">
            {lessonCount(p.ready, p.total)}
          </Badge>
          <Badge variant="secondary" size="sm" className="font-normal tabular-nums">
            ~{courseHours(course)} h
          </Badge>
        </div>

        {enrolled && p.done > 0 && (
          <div className="flex flex-col gap-1.5">
            <ProgressBar value={p.done / p.ready} label={`${course.title} progress`} />
            <span className="text-xs text-muted-foreground tabular-nums">
              {p.done} of {p.ready} done
            </span>
          </div>
        )}

        {/* above the title's stretched link, so the button is what a click on the foot does */}
        <div className="relative z-10 mt-auto pt-1">
          {!enrolled ? (
            <Button variant="outline" className="w-full" onClick={() => progress.enroll(course.id)}>
              <PlusIcon />
              Enroll
            </Button>
          ) : complete ? (
            <Button variant="outline" asChild className="w-full">
              <a href={`#/learn/${course.id}`}>
                <CheckIcon />
                Finished
              </a>
            </Button>
          ) : next ? (
            <Button asChild className="w-full">
              <a href={next.href}>
                {p.done > 0 ? "Continue" : "Start"}
                <ArrowRightIcon />
              </a>
            </Button>
          ) : (
            <Button variant="outline" className="w-full" disabled>
              Being written
            </Button>
          )}
        </div>
      </div>
    </article>
  )
}

function Grid({ title, list }: { title: string; list: Course[] }) {
  return (
    <section className="flex flex-col gap-4">
      <h2 className="text-xs font-semibold tracking-[0.14em] text-muted-foreground uppercase">{title}</h2>
      <div className="grid gap-5 sm:grid-cols-2 lg:grid-cols-3">
        {list.map((c) => (
          <CourseCard key={c.id} course={c} />
        ))}
      </div>
    </section>
  )
}

export function CatalogPage() {
  const mine = useEnrolledCourses()
  const rest = courses.filter((c) => !mine.includes(c))
  const lessons = courses.reduce((a, c) => a + c.modules.reduce((b, m) => b + m.lessons.filter((l) => l.ready).length, 0), 0)

  return (
    <div className="landing flex flex-col">
      <section className="relative overflow-hidden">
        <div className={cn(PAGE, "flex flex-col items-center gap-6 pt-16 pb-4 text-center md:pt-24")}>
          <h1 className="max-w-3xl text-4xl font-extrabold tracking-tight text-balance md:text-6xl">
            Learn the tool,
            <br />
            <Marker>not the tutorial.</Marker>
          </h1>
          <p className="max-w-xl text-base leading-7 text-muted-foreground md:text-lg">
            Short lessons, a real terminal in a private sandbox on your own machine, and exams that grade what you actually ran.
          </p>
          <p className="text-sm text-muted-foreground tabular-nums">
            {courses.length} courses · {lessons.toLocaleString()} lessons · graded on a real machine
          </p>
          <div className="mt-2 flex flex-wrap items-center justify-center gap-3">
            <Button
              size="lg"
              onClick={scrollToCourses}
              className="rounded-full bg-foreground px-6 text-background hover:bg-foreground/90 focus-visible:ring-foreground/30"
            >
              Browse courses
              <ArrowRightIcon />
            </Button>
            <Button size="lg" variant="ghost" asChild className="rounded-full px-5">
              <a href="#/sandbox">Open the sandbox</a>
            </Button>
          </div>
        </div>
        <Hills />
      </section>

      <section id="courses" className="scroll-mt-20 border-t bg-background">
        <div className={cn(PAGE, "flex flex-col gap-12 py-14 md:py-16")}>
          {mine.length > 0 && <Grid title="Your courses" list={mine} />}
          {rest.length > 0 && <Grid title={mine.length > 0 ? "More courses" : "Courses"} list={rest} />}
        </div>
      </section>
    </div>
  )
}
