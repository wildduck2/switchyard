import {
  ArrowLeftIcon,
  BarChart3Icon,
  ChevronRightIcon,
  FileCheck2Icon,
  LayoutGridIcon,
  LayoutListIcon,
  LibraryBigIcon,
  LockIcon,
  RotateCcwIcon,
  TerminalSquareIcon,
} from "lucide-react"
import { Fragment, memo, useCallback, useEffect, useMemo, useRef, useState } from "react"

import { Logo } from "@/app/logo"
import { type Route, routeCourse } from "@/app/router"
import { partToOpen } from "@/app/sidebar-parts"
import { saveTree, savedTree, treeToOpen } from "@/app/sidebar-open"
import { cn } from "@/lib/utils"
import {
  Sidebar,
  SidebarContent,
  SidebarGroup,
  SidebarGroupContent,
  SidebarGroupLabel,
  SidebarHeader,
  SidebarMenu,
  SidebarMenuBadge,
  SidebarMenuButton,
  SidebarMenuItem,
  SidebarMenuSub,
  SidebarMenuSubButton,
  SidebarMenuSubItem,
  SidebarRail,
  useSidebar,
} from "@/ui/sidebar"
import { Collapse } from "@/ui/collapse"
import { CourseIcon } from "@/blocks/course-icon"
import { courses, examKey, getCourse, lessonKey, modulesByPart } from "@/content"
import { examPassed, useProgress } from "@/progress/store"
import type { Course, Module } from "@switchyard/kit/types"
import { StateIcon } from "@/blocks/state-badge"
import { useSandboxStatus } from "@/sandbox/sandbox-status"
import { ProgressBar, StatusIcon, useCourseProgress, useLessonStatus, useModuleProgress } from "@/blocks/status"
import { useLessonLocked, useLessonsLeft } from "@/progress/gating"

const LessonLink = memo(function LessonLink({
  course,
  module,
  lesson,
  active,
}: {
  course: Course
  module: Module
  lesson: Module["lessons"][number]
  active: boolean
}) {
  const status = useLessonStatus(lessonKey(course.id, module.id, lesson.id), lesson.ready)
  const locked = useLessonLocked(course, module.id, lesson.id)
  if (lesson.ready && locked)
    return (
      <SidebarMenuSubItem>
        <SidebarMenuSubButton
          aria-disabled
          className="cursor-default text-muted-foreground/70 hover:bg-transparent"
          title={`${lesson.title} — finish the lesson before this one first`}
        >
          <LockIcon className="size-3.5 shrink-0 text-muted-foreground/60" />
          <span>{lesson.title}</span>
        </SidebarMenuSubButton>
      </SidebarMenuSubItem>
    )
  if (!lesson.ready)
    return (
      <SidebarMenuSubItem>
        <SidebarMenuSubButton aria-disabled className="cursor-default text-muted-foreground/70 hover:bg-transparent" title={`${lesson.title} (coming soon)`}>
          <StatusIcon status="planned" />
          <span>{lesson.title}</span>
        </SidebarMenuSubButton>
      </SidebarMenuSubItem>
    )
  return (
    <SidebarMenuSubItem>
      <SidebarMenuSubButton asChild isActive={active}>
        <a href={`#/learn/${course.id}/${module.id}/${lesson.id}`} title={lesson.title}>
          <StatusIcon status={status} />
          <span>{lesson.title}</span>
        </a>
      </SidebarMenuSubButton>
    </SidebarMenuSubItem>
  )
})

const ExamLink = memo(function ExamLink({ course, module, active }: { course: Course; module: Module; active: boolean }) {
  const passed = useProgress((s) => {
    const e = s.exams[examKey(course.id, module.id)]
    return e ? examPassed(e, true) : false
  })
  const left = useLessonsLeft(course, module)
  if (left > 0)
    return (
      <SidebarMenuSubItem>
        <SidebarMenuSubButton
          aria-disabled
          className="cursor-default text-muted-foreground/70 hover:bg-transparent"
          title={`The exam opens when this module's lessons are done — ${left} left`}
        >
          <LockIcon className="size-3.5 shrink-0 text-muted-foreground/60" />
          <span>Module exam</span>
        </SidebarMenuSubButton>
      </SidebarMenuSubItem>
    )
  return (
    <SidebarMenuSubItem>
      <SidebarMenuSubButton asChild isActive={active}>
        <a href={`#/learn/${course.id}/${module.id}/exam`}>
          <FileCheck2Icon className={cn(passed ? "!text-success" : "!text-muted-foreground")} />
          <span>Module exam</span>
        </a>
      </SidebarMenuSubButton>
    </SidebarMenuSubItem>
  )
})

/**
 * One module and, under it, its lessons. Its props are plain values (which of its pages is on
 * screen, if any, and whether it is open) so that it is memoized: opening a part or a module, or
 * moving to another page, renders only the modules it changes.
 */
const ModuleItem = memo(function ModuleItem({
  course,
  module,
  index,
  page,
  lesson,
  open,
  onToggle,
}: {
  course: Course
  module: Module
  index: number
  /** the page of this module on screen, if one is */
  page?: "module" | "lesson" | "exam"
  lesson?: string
  open: boolean
  onToggle: (id: string) => void
}) {
  const p = useModuleProgress(course, module)
  const { state, isMobile } = useSidebar()
  const planned = p.ready === 0
  // collapsed to icons there is no room for the lessons, so a module is its number and opens its page
  const collapsed = state === "collapsed" && !isMobile
  const id = `${course.id}-module-${module.id}`
  return (
    <SidebarMenuItem>
      <SidebarMenuButton
        onClick={
          collapsed
            ? () => {
                window.location.hash = `#/learn/${course.id}/${module.id}`
              }
            : () => onToggle(module.id)
        }
        isActive={page !== undefined && (collapsed || page === "module")}
        aria-expanded={collapsed ? undefined : open}
        aria-controls={collapsed ? undefined : id}
        tooltip={`${index + 1}. ${module.title}`}
        className="pe-12"
      >
        <span aria-hidden className="hidden w-4 shrink-0 text-center text-xs tabular-nums group-data-[collapsible=icon]:block">
          {index + 1}
        </span>
        <ChevronRightIcon
          className={cn("!size-3.5 text-muted-foreground transition-transform duration-200 group-data-[collapsible=icon]:hidden", open && "rotate-90")}
        />
        <span className={cn("truncate group-data-[collapsible=icon]:sr-only", planned && "text-muted-foreground")} title={module.title}>
          <span className="me-1.5 text-muted-foreground tabular-nums">{index + 1}.</span>
          {module.title}
        </span>
      </SidebarMenuButton>
      <SidebarMenuBadge className={p.done === p.ready && p.ready > 0 ? "text-success" : "text-muted-foreground"}>
        {planned ? "soon" : `${p.done}/${p.ready}`}
      </SidebarMenuBadge>
      <Collapse id={id} open={open}>
        <SidebarMenuSub>
          {module.lessons.map((l) => (
            <LessonLink key={l.id} course={course} module={module} lesson={l} active={page === "lesson" && lesson === l.id} />
          ))}
          {module.hasExam && <ExamLink course={course} module={module} active={page === "exam"} />}
          <SidebarMenuSubItem>
            <SidebarMenuSubButton asChild size="sm" className="text-muted-foreground">
              <a href={`#/learn/${course.id}/${module.id}`}>Module overview</a>
            </SidebarMenuSubButton>
          </SidebarMenuSubItem>
        </SidebarMenuSub>
      </Collapse>
    </SidebarMenuItem>
  )
})

/** `s` with `key` added if it was missing, or taken out if it was there */
function toggled(s: Set<string>, key: string) {
  const n = new Set(s)
  if (n.has(key)) n.delete(key)
  else n.add(key)
  return n
}

function ModuleTree({ course, route }: { course: Course; route: Route }) {
  const here = "module" in route && route.course === course.id ? route : null
  const current = here?.module ?? null
  const groups = useMemo(() => modulesByPart(course), [course])
  const { state, isMobile } = useSidebar()
  const icons = state === "collapsed" && !isMobile
  // what was open last time in this course, with the page on screen; the parts are an accordion:
  // the one holding the page on screen opens, the others stay as left
  const [first] = useState(() => treeToOpen(savedTree(course.id), current, course.modules[0]?.id, partToOpen(groups, current)))
  const [open, setOpen] = useState<Set<string>>(first.modules)
  const [parts, setParts] = useState<Set<string>>(first.parts)
  useEffect(() => {
    if (current) setOpen((s) => (s.has(current) ? s : new Set(s).add(current)))
    const p = partToOpen(groups, current)
    if (current && p) setParts((s) => (s.has(p) ? s : new Set(s).add(p)))
  }, [current, groups])
  useEffect(() => saveTree(course.id, { modules: [...open], parts: [...parts] }), [course.id, open, parts])
  // one function for every module, so a toggle does not hand each of them a new one
  const toggleModule = useCallback((id: string) => setOpen((s) => toggled(s, id)), [])
  const items = (g: (typeof groups)[number]) =>
    g.modules.map(({ module: m, index }) => {
      const on = here?.module === m.id ? here : null
      return (
        <ModuleItem
          key={m.id}
          course={course}
          module={m}
          index={index}
          page={on?.page}
          lesson={on?.page === "lesson" ? on.lesson : undefined}
          open={open.has(m.id)}
          onToggle={toggleModule}
        />
      )
    })
  return (
    <SidebarGroup>
      <SidebarGroupContent>
        <SidebarMenu>
          {groups.map((g, i) => {
            const part = g.part
            if (!part) return <Fragment key="">{items(g)}</Fragment>
            const shown = parts.has(part)
            const id = `${course.id}-part-${i}`
            return (
              <li key={part} className="flex flex-col">
                {/* the same size as the modules under it, set apart by weight and the open chevron */}
                <button
                  type="button"
                  aria-expanded={shown}
                  aria-controls={id}
                  onClick={() => setParts((s) => toggled(s, part))}
                  className="flex h-9 w-full items-center gap-2 rounded-md px-2 text-start text-sm font-semibold text-sidebar-foreground outline-hidden ring-sidebar-ring transition-colors hover:bg-sidebar-accent hover:text-sidebar-accent-foreground focus-visible:ring-2 group-data-[collapsible=icon]:hidden"
                >
                  <span className="min-w-0 flex-1 truncate">{part}</span>
                  <span className="flex size-6 shrink-0 items-center justify-center rounded-sm text-muted-foreground">
                    <ChevronRightIcon className={cn("size-3.5 transition-transform duration-200", shown && "rotate-90")} />
                  </span>
                </button>
                {/* collapsed to icons every module shows, as a number: there is no header to open */}
                <Collapse id={id} open={shown || icons}>
                  <SidebarMenu>{items(g)}</SidebarMenu>
                </Collapse>
              </li>
            )
          })}
        </SidebarMenu>
      </SidebarGroupContent>
    </SidebarGroup>
  )
}

/** the sidebar inside a course: a way back, the course and its progress, and its modules, nothing else */
/**
 * The course at the head of its sidebar, as one card: its logo, its title, and how far along it
 * is in words and as a bar. The whole card leads to the progress page, where those numbers come
 * from; collapsed to icons it is the logo, and its tooltip carries the rest.
 */
function CourseHeader({ course }: { course: Course }) {
  const p = useCourseProgress(course)
  const done = p.ready ? `${p.done} of ${p.ready} lessons done` : "Lessons coming soon"
  return (
    <SidebarMenuButton
      asChild
      size="lg"
      tooltip={`${course.title}: ${done}`}
      className="h-auto flex-col items-stretch gap-2.5 px-2 py-2 group-data-[collapsible=icon]:gap-0"
    >
      <a href="#/progress" aria-label={`${course.title}, ${done}. See your progress`}>
        <span className="flex min-w-0 items-center gap-2.5">
          <span className="flex size-8 shrink-0 items-center justify-center rounded-lg bg-primary text-primary-foreground">
            <CourseIcon icon={course.icon} className="size-4.5" />
          </span>
          <span className="grid min-w-0 flex-1 leading-tight">
            <span className="truncate font-semibold">{course.title}</span>
            <span className="truncate text-xs text-muted-foreground tabular-nums">{done}</span>
          </span>
          <BarChart3Icon className="!size-3.5 shrink-0 text-muted-foreground" />
        </span>
        {p.ready > 0 && (
          <ProgressBar value={p.done / p.ready} label={`${course.title} progress`} className="h-1 bg-foreground/10 group-data-[collapsible=icon]:hidden" />
        )}
      </a>
    </SidebarMenuButton>
  )
}

function CourseNav({ course, route, motion }: { course: Course; route: Route; motion?: string }) {
  return (
    <>
      <SidebarHeader className={cn("gap-1 border-b border-sidebar-border", motion)}>
        <SidebarMenu>
          <SidebarMenuItem>
            <SidebarMenuButton asChild size="sm" tooltip="All courses" className="text-muted-foreground">
              <a href="#/">
                <ArrowLeftIcon />
                <span>All courses</span>
              </a>
            </SidebarMenuButton>
          </SidebarMenuItem>
          <SidebarMenuItem>
            <CourseHeader course={course} />
          </SidebarMenuItem>
        </SidebarMenu>
      </SidebarHeader>
      <SidebarContent className={motion}>
        <SidebarGroup className="pb-0">
          <SidebarGroupContent>
            <SidebarMenu>
              <SidebarMenuItem>
                <SidebarMenuButton asChild isActive={route.page === "course"} tooltip="Overview">
                  <a href={`#/learn/${course.id}`}>
                    <LayoutListIcon />
                    <span>Overview</span>
                  </a>
                </SidebarMenuButton>
              </SidebarMenuItem>
              <SidebarMenuItem>
                <SidebarMenuButton asChild isActive={route.page === "resources"} tooltip="Resources">
                  <a href={`#/learn/${course.id}/resources`}>
                    <LibraryBigIcon />
                    <span>Resources</span>
                  </a>
                </SidebarMenuButton>
              </SidebarMenuItem>
            </SidebarMenu>
          </SidebarGroupContent>
        </SidebarGroup>
        <ModuleTree course={course} route={route} />
      </SidebarContent>
    </>
  )
}

/** the sidebar outside every course: the app's pages, and one link into each course */
function HomeNav({ route, motion }: { route: Route; motion?: string }) {
  const sb = useSandboxStatus()
  const page = route.page
  const nav = [
    { href: "#/", label: "Catalog", icon: LayoutGridIcon, active: page === "catalog" },
    { href: "#/sandbox", label: "Sandbox", icon: TerminalSquareIcon, active: page === "sandbox", dot: true },
    { href: "#/progress", label: "Progress", icon: BarChart3Icon, active: page === "progress" },
    { href: "#/review", label: "Review", icon: RotateCcwIcon, active: page === "review" },
  ]
  return (
    <>
      <SidebarHeader className={motion}>
        <SidebarMenu>
          <SidebarMenuItem>
            <SidebarMenuButton size="lg" asChild>
              <a href="#/">
                <Logo className="size-8" />
                <div className="grid min-w-0 leading-tight">
                  <span className="truncate font-semibold">Switchyard</span>
                  <span className="truncate text-xs text-muted-foreground">Learn by doing</span>
                </div>
              </a>
            </SidebarMenuButton>
          </SidebarMenuItem>
        </SidebarMenu>
      </SidebarHeader>
      <SidebarContent className={motion}>
        <SidebarGroup>
          <SidebarGroupContent>
            <SidebarMenu>
              {nav.map((n) => (
                <SidebarMenuItem key={n.href}>
                  <SidebarMenuButton asChild isActive={n.active} tooltip={n.label}>
                    <a href={n.href}>
                      <n.icon />
                      <span>{n.label}</span>
                    </a>
                  </SidebarMenuButton>
                  {n.dot && (
                    <SidebarMenuBadge>
                      <StateIcon tone={sb.tone} />
                    </SidebarMenuBadge>
                  )}
                </SidebarMenuItem>
              ))}
            </SidebarMenu>
          </SidebarGroupContent>
        </SidebarGroup>
        <SidebarGroup>
          <SidebarGroupLabel>Courses</SidebarGroupLabel>
          <SidebarGroupContent>
            <SidebarMenu>
              {courses.map((c) => (
                <SidebarMenuItem key={c.id}>
                  <SidebarMenuButton asChild tooltip={c.title} className="pe-8">
                    <a href={`#/learn/${c.id}`}>
                      <CourseIcon icon={c.icon} />
                      <span title={c.title}>{c.title}</span>
                    </a>
                  </SidebarMenuButton>
                  <SidebarMenuBadge>
                    <ChevronRightIcon className="size-3.5 text-muted-foreground" />
                  </SidebarMenuBadge>
                </SidebarMenuItem>
              ))}
            </SidebarMenu>
          </SidebarGroupContent>
        </SidebarGroup>
      </SidebarContent>
    </>
  )
}

export function AppSidebar({ route }: { route: Route }) {
  const id = routeCourse(route)
  const course = id ? getCourse(id) : undefined
  // a page inside a course swaps the whole sidebar for that course's; the swap slides in the
  // direction of travel, and the first render does not move
  const view = course ? course.id : "home"
  const last = useRef<string | null>(null)
  const motion =
    last.current !== null && last.current !== view
      ? cn("animate-in fade-in-0 duration-200 motion-reduce:animate-none", course ? "slide-in-from-right-3" : "slide-in-from-left-3")
      : undefined
  useEffect(() => {
    last.current = view
  }, [view])
  return (
    <Sidebar collapsible="icon">
      {course ? <CourseNav key={course.id} course={course} route={route} motion={motion} /> : <HomeNav route={route} motion={motion} />}
      <SidebarRail />
    </Sidebar>
  )
}
