import { ArrowRightIcon, CheckIcon, CircleCheckIcon, FlaskConicalIcon, LibraryBigIcon, type LucideIcon, PlusIcon, ServerIcon, TerminalIcon } from "lucide-react"
import { useEffect, useSyncExternalStore } from "react"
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
import { Marker } from "@/blocks/marker"
import { cn } from "@/lib/utils"

/** scroll the course grid into view without touching the hash (an anchor would break the router) */
export function scrollToCourses() {
  document.getElementById("courses")?.scrollIntoView({ behavior: "smooth", block: "start" })
}

// set when "Courses" is clicked from another page: we navigate home, and the catalog scrolls to the
// grid once it has mounted (the element only exists on this page)
let scrollOnMount = false

/** jump to the course grid from anywhere: scroll if it is on screen, else go home and land on it */
export function goToCourses() {
  if (document.getElementById("courses")) {
    scrollToCourses()
    return
  }
  scrollOnMount = true
  window.location.hash = "#/"
}

// whether the course grid has scrolled into view, so the top nav can light "Courses" as you reach
// it and keep "Home" lit while you are above it. the catalog owns the observer; other pages read
// false, since the grid is not mounted there.
let coursesInView = false
const inViewSubs = new Set<() => void>()
function setCoursesInView(v: boolean) {
  if (v === coursesInView) return
  coursesInView = v
  for (const notify of inViewSubs) notify()
}
export function useCoursesInView() {
  return useSyncExternalStore(
    (cb) => {
      inViewSubs.add(cb)
      return () => inViewSubs.delete(cb)
    },
    () => coursesInView,
    () => false,
  )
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

/** the layered hills that close the hero: overlapping dark masses with hairline contour ridges, each
 *  layer drifting at its own pace so the ridges breathe. The back layer only ever sinks, never
 *  lifts, so the fill stays solid to the bottom edge. */
function Hills() {
  return (
    <div aria-hidden className="pointer-events-none mt-auto w-full overflow-hidden">
      <svg aria-hidden className="block h-[34vh] min-h-44 w-full md:h-[40vh]" viewBox="0 0 1922 521" preserveAspectRatio="none" fill="none">
        {/* the layers are drawn a touch wider than the viewBox so they can drift sideways without
            baring an edge; the viewBox clips the overflow, so the svg itself never exceeds its box
            and the page keeps no horizontal scroll */}
        <g transform="translate(961 260) scale(1.06 1) translate(-961 -260)">
          <g className="hill hill-back">
            <path
              fill="var(--hill)"
              d="M0.695312 33.8084C71.8058 102.717 142.916 171.625 214.03 149.008C285.141 126.391 356.251 12.2453 427.362 1.80954C498.472 -8.62962 569.583 84.6381 640.696 123.407C711.807 162.18 782.917 146.451 854.028 110.608C925.138 74.7662 996.252 18.8109 1067.36 27.4073C1138.47 36.0037 1209.58 109.152 1280.69 110.608C1351.81 112.065 1422.92 41.8308 1494.03 33.8084C1565.14 25.786 1636.25 79.9723 1707.36 97.8095C1778.47 115.643 1849.58 97.1248 1920.7 78.6095V520.21C1849.58 520.21 1778.47 520.21 1707.36 520.21C1636.25 520.21 1565.14 520.21 1494.03 520.21C1422.92 520.21 1351.81 520.21 1280.69 520.21C1209.58 520.21 1138.47 520.21 1067.36 520.21C996.252 520.21 925.138 520.21 854.028 520.21C782.917 520.21 711.807 520.21 640.696 520.21C569.583 520.21 498.472 520.21 427.362 520.21C356.251 520.21 285.141 520.21 214.03 520.21C142.916 520.21 71.8058 520.21 0.695312 520.21V33.8084Z"
            />
            <path
              stroke="var(--contour)"
              strokeWidth={2}
              d="M0.695312 33.8084C71.8058 102.717 142.916 171.625 214.03 149.008C285.141 126.391 356.251 12.2453 427.362 1.80954C498.472 -8.62962 569.583 84.6381 640.696 123.407C711.807 162.18 782.917 146.451 854.028 110.608C925.138 74.7662 996.252 18.8109 1067.36 27.4073C1138.47 36.0037 1209.58 109.152 1280.69 110.608C1351.81 112.065 1422.92 41.8308 1494.03 33.8084C1565.14 25.786 1636.25 79.9723 1707.36 97.8095C1778.47 115.643 1849.58 97.1248 1920.7 78.6095"
            />
          </g>
          <g className="hill hill-mid">
            <path
              fill="var(--hill)"
              d="M0.695312 200.207C71.8058 193.477 142.916 186.747 214.03 174.61C285.141 162.469 356.251 144.924 427.362 123.407C498.472 101.895 569.583 76.4111 640.696 85.0074C711.807 93.6072 782.917 136.287 854.028 168.209C925.138 200.13 996.252 221.297 1067.36 213.01C1138.47 204.719 1209.58 166.977 1280.69 142.607C1351.81 118.242 1422.92 107.249 1494.03 97.8097C1565.14 88.3708 1636.25 80.4827 1707.36 85.0074C1778.47 89.5355 1849.58 106.47 1920.7 123.407V520.21C1849.58 520.21 1778.47 520.21 1707.36 520.21C1636.25 520.21 1565.14 520.21 1494.03 520.21C1422.92 520.21 1351.81 520.21 1280.69 520.21C1209.58 520.21 1138.47 520.21 1067.36 520.21C996.252 520.21 925.138 520.21 854.028 520.21C782.917 520.21 711.807 520.21 640.696 520.21C569.583 520.21 498.472 520.21 427.362 520.21C356.251 520.21 285.141 520.21 214.03 520.21C142.916 520.21 71.8058 520.21 0.695312 520.21V200.207Z"
            />
            <path
              stroke="var(--contour)"
              strokeWidth={2}
              d="M0.695312 200.207C71.8058 193.477 142.916 186.747 214.03 174.61C285.141 162.469 356.251 144.924 427.362 123.407C498.472 101.895 569.583 76.4111 640.696 85.0074C711.807 93.6072 782.917 136.287 854.028 168.209C925.138 200.13 996.252 221.297 1067.36 213.01C1138.47 204.719 1209.58 166.977 1280.69 142.607C1351.81 118.242 1422.92 107.249 1494.03 97.8097C1565.14 88.3708 1636.25 80.4827 1707.36 85.0074C1778.47 89.5355 1849.58 106.47 1920.7 123.407"
            />
          </g>
          <g className="hill hill-front">
            <path
              fill="var(--hill)"
              d="M0.695312 155.41C71.8058 157.79 142.916 160.166 214.03 168.209C285.141 176.251 356.251 189.953 427.362 213.01C498.472 236.063 569.583 268.475 640.696 289.81C711.807 311.144 782.917 321.406 854.028 315.407C925.138 309.412 996.252 287.158 1067.36 283.409C1138.47 279.659 1209.58 294.412 1280.69 270.61C1351.81 246.804 1422.92 184.445 1494.03 193.81C1565.14 203.171 1636.25 284.254 1707.36 296.207C1778.47 308.164 1849.58 250.987 1920.7 193.81V520.21C1849.58 520.21 1778.47 520.21 1707.36 520.21C1636.25 520.21 1565.14 520.21 1494.03 520.21C1422.92 520.21 1351.81 520.21 1280.69 520.21C1209.58 520.21 1138.47 520.21 1067.36 520.21C996.252 520.21 925.138 520.21 854.028 520.21C782.917 520.21 711.807 520.21 640.696 520.21C569.583 520.21 498.472 520.21 427.362 520.21C356.251 520.21 285.141 520.21 214.03 520.21C142.916 520.21 71.8058 520.21 0.695312 520.21V155.41Z"
            />
            <path
              stroke="var(--contour)"
              strokeWidth={2}
              d="M0.695312 155.41C71.8058 157.79 142.916 160.166 214.03 168.209C285.141 176.251 356.251 189.953 427.362 213.01C498.472 236.063 569.583 268.475 640.696 289.81C711.807 311.144 782.917 321.406 854.028 315.407C925.138 309.412 996.252 287.158 1067.36 283.409C1138.47 279.659 1209.58 294.412 1280.69 270.61C1351.81 246.804 1422.92 184.445 1494.03 193.81C1565.14 203.171 1636.25 284.254 1707.36 296.207C1778.47 308.164 1849.58 250.987 1920.7 193.81"
            />
          </g>
        </g>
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
      className="relative flex flex-col overflow-hidden rounded-2xl border bg-card transition-colors duration-200 hover:border-[color-mix(in_oklab,var(--brand)_35%,var(--border))] focus-within:border-[color-mix(in_oklab,var(--brand)_45%,var(--border))]"
    >
      <div className="relative flex h-36 items-center justify-center" style={{ backgroundColor: "color-mix(in oklab, var(--brand) 10%, var(--card))" }}>
        <CourseIcon icon={course.icon} brand className="size-16" />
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

function Grid({ title, list }: { title?: string; list: Course[] }) {
  return (
    <section className="flex flex-col gap-4">
      {title && <h3 className="text-xs font-semibold tracking-[0.14em] text-muted-foreground uppercase">{title}</h3>}
      <div className="grid gap-5 sm:grid-cols-2 lg:grid-cols-3">
        {list.map((c) => (
          <CourseCard key={c.id} course={c} />
        ))}
      </div>
    </section>
  )
}

/** the reasons this place is different: a card grid with the heading sitting in the first cell */
const WHY: { icon: LucideIcon; title: string; body: string }[] = [
  {
    icon: TerminalIcon,
    title: "A real terminal",
    body: "A full shell in a private sandbox, with the real tools already installed.",
  },
  {
    icon: CircleCheckIcon,
    title: "Graded on what you ran",
    body: "The exam reads the state you left: the container you built, the table you migrated.",
  },
  {
    icon: FlaskConicalIcon,
    title: "Short lessons, real labs",
    body: "A few minutes of reading, then a task you run yourself.",
  },
  {
    icon: ServerIcon,
    title: "Yours and private",
    body: "The sandbox lives on your machine. Break it, reset, and try again.",
  },
  {
    icon: LibraryBigIcon,
    title: "Courses that go deep",
    body: "Each one is a full course, not a crash course, from first command to fluent.",
  },
]

/** the "why learn here" band: the intro in the first grid cell, five feature cards filling the rest */
function WhySection() {
  return (
    <section className="bg-background">
      <div className={cn(PAGE, "py-16 md:py-20")}>
        <div className="grid gap-5 md:grid-cols-2 lg:grid-cols-3">
          <div className="flex flex-col justify-center gap-4 md:pr-6">
            <h2 className="text-3xl font-bold tracking-tight text-balance md:text-4xl">Why learn here</h2>
            <p className="leading-7 text-muted-foreground">
              Most courses have you read about a tool. Here you open a terminal and use it, and the exam grades what you actually did.
            </p>
          </div>
          {WHY.map((f) => (
            <div key={f.title} className="flex flex-col gap-3 rounded-2xl border bg-card p-6">
              <span className="inline-flex size-11 items-center justify-center rounded-xl bg-muted text-foreground">
                <f.icon className="size-5" />
              </span>
              <h3 className="text-base font-semibold text-foreground">{f.title}</h3>
              <p className="text-sm leading-6 text-muted-foreground">{f.body}</p>
            </div>
          ))}
        </div>
      </div>
    </section>
  )
}

export function CatalogPage() {
  const mine = useEnrolledCourses()
  const rest = courses.filter((c) => !mine.includes(c))
  const lessons = courses.reduce((a, c) => a + c.modules.reduce((b, m) => b + m.lessons.filter((l) => l.ready).length, 0), 0)

  // arrived here from "Courses" on another page: the route change scrolls the window to the top, so
  // land on the grid once it exists. two frames clear that scroll-to-top and let the hero settle,
  // so the smooth scroll lands on the grid rather than short of it. the flag is cleared inside the
  // callback, not here: StrictMode runs the effect twice (setup, cleanup, setup) and clearing it in
  // the body would let the second setup bail out before the scroll ever ran.
  useEffect(() => {
    if (!scrollOnMount) return
    let raf = requestAnimationFrame(() => {
      raf = requestAnimationFrame(() => {
        scrollOnMount = false
        scrollToCourses()
      })
    })
    return () => cancelAnimationFrame(raf)
  }, [])

  // light "Courses" in the top nav while the grid is the part of the page on screen
  useEffect(() => {
    const el = document.getElementById("courses")
    if (!el) return
    const io = new IntersectionObserver(([e]) => setCoursesInView(e.isIntersecting), { rootMargin: "0px 0px -55% 0px" })
    io.observe(el)
    return () => {
      io.disconnect()
      setCoursesInView(false)
    }
  }, [])

  return (
    <div className="landing flex flex-col">
      {/* the hero fills the first screen (minus the sticky nav) so the hills always land flush at the
          foot of the viewport; mt-auto below pushes them down whatever the screen height */}
      <section className="relative flex min-h-[calc(100svh-4rem)] flex-col overflow-hidden">
        <div className={cn(PAGE, "flex flex-col items-center gap-6 pt-16 pb-4 text-center md:pt-24")}>
          <h1 className="max-w-5xl text-5xl font-extrabold leading-[1.03] tracking-tight text-balance sm:text-6xl md:text-7xl">
            Don't duck the terminal.
            <br />
            <Marker>Dive in and run it.</Marker>
          </h1>
          <p className="max-w-xl text-base leading-7 text-muted-foreground md:text-lg">
            Short lessons, a real terminal in a private sandbox, and exams that grade what you actually ran.
          </p>
          <p className="text-sm text-muted-foreground tabular-nums">
            {courses.length} courses · {lessons.toLocaleString()} lessons · graded on a real machine
          </p>
          <div className="mt-2 flex flex-wrap items-center justify-center gap-3">
            <Button size="lg" onClick={scrollToCourses} className="bg-foreground px-6 text-background hover:bg-foreground/90 focus-visible:ring-foreground/30">
              Browse courses
              <ArrowRightIcon />
            </Button>
            <Button size="lg" variant="ghost" asChild className="px-5">
              <a href="#/sandbox">Open the sandbox</a>
            </Button>
          </div>
        </div>
        <Hills />
      </section>

      <WhySection />

      <section id="courses" className="scroll-mt-20 border-t bg-background">
        <div className={cn(PAGE, "flex flex-col gap-10 py-16 md:py-20")}>
          <div className="flex flex-col gap-3">
            <h2 className="text-3xl font-bold tracking-tight text-balance md:text-4xl">Pick a course</h2>
            <p className="max-w-xl leading-7 text-muted-foreground">
              Each runs in the sandbox and ends with a graded exam. Enroll to keep your place, or dive straight in.
            </p>
          </div>
          {mine.length > 0 && <Grid title="Your courses" list={mine} />}
          {rest.length > 0 && <Grid title={mine.length > 0 ? "More courses" : undefined} list={rest} />}
        </div>
      </section>
    </div>
  )
}
