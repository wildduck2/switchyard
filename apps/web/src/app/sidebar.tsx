import {
  BarChart3Icon,
  BookOpenTextIcon,
  ChevronRightIcon,
  FileCheck2Icon,
  LayoutGridIcon,
  LibraryBigIcon,
  LockIcon,
  RotateCcwIcon,
  TerminalSquareIcon,
} from "lucide-react"
import { Fragment, useEffect, useState } from "react"

import { Logo } from "@/app/logo"
import { type Route, routeCourse } from "@/app/router"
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
} from "@/ui/sidebar"
import { courses, examKey, getCourse, lessonKey, modulesByPart } from "@/content"
import { examPassed, useProgress } from "@/progress/store"
import type { Course, Module } from "@switchyard/kit/types"
import { StatusDot, useSandbox } from "@/sandbox/sandbox-status"
import { StatusIcon, useLessonStatus, useModuleProgress } from "@/blocks/status"
import { useLessonLocked, useLessonsLeft } from "@/progress/gating"

function LessonLink({ course, module, lesson, active }: { course: Course; module: Module; lesson: Module["lessons"][number]; active: boolean }) {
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
}

function ExamLink({ course, module, active }: { course: Course; module: Module; active: boolean }) {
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
}

function ModuleItem({
  course,
  module,
  index,
  route,
  open,
  onToggle,
}: {
  course: Course
  module: Module
  index: number
  route: Route
  open: boolean
  onToggle: () => void
}) {
  const p = useModuleProgress(course, module)
  const here = "module" in route && route.course === course.id && route.module === module.id
  const planned = p.ready === 0
  return (
    <SidebarMenuItem>
      <SidebarMenuButton onClick={onToggle} isActive={here && route.page === "module"} aria-expanded={open} tooltip={module.title} className="pe-12">
        <ChevronRightIcon className={cn("!size-3.5 text-muted-foreground transition-transform duration-200", open && "rotate-90")} />
        <span className={cn("truncate", planned && "text-muted-foreground")} title={module.title}>
          <span className="me-1.5 text-muted-foreground tabular-nums">{index + 1}.</span>
          {module.title}
        </span>
      </SidebarMenuButton>
      <SidebarMenuBadge className={cn("text-[11px] font-normal", p.done === p.ready && p.ready > 0 ? "text-success" : "text-muted-foreground")}>
        {planned ? "soon" : `${p.done}/${p.ready}`}
      </SidebarMenuBadge>
      {open && (
        <SidebarMenuSub className="animate-in fade-in-0 slide-in-from-top-1 duration-200">
          {module.lessons.map((l) => (
            <LessonLink key={l.id} course={course} module={module} lesson={l} active={route.page === "lesson" && here && route.lesson === l.id} />
          ))}
          {module.hasExam && <ExamLink course={course} module={module} active={route.page === "exam" && here} />}
          <SidebarMenuSubItem>
            <SidebarMenuSubButton asChild size="sm" className="text-muted-foreground">
              <a href={`#/learn/${course.id}/${module.id}`}>Module overview</a>
            </SidebarMenuSubButton>
          </SidebarMenuSubItem>
        </SidebarMenuSub>
      )}
    </SidebarMenuItem>
  )
}

function CourseTree({ course, route }: { course: Course; route: Route }) {
  const current = "module" in route && route.course === course.id ? route.module : null
  const [open, setOpen] = useState<Set<string>>(() => new Set([current ?? course.modules[0]?.id]))
  useEffect(() => {
    if (current) setOpen((s) => (s.has(current) ? s : new Set(s).add(current)))
  }, [current])
  return (
    <SidebarGroup>
      <SidebarGroupLabel asChild>
        <a href={`#/learn/${course.id}`} className="hover:text-sidebar-foreground">
          {course.title}
        </a>
      </SidebarGroupLabel>
      <SidebarGroupContent>
        <SidebarMenu>
          {modulesByPart(course).map((g) => (
            <Fragment key={g.part ?? ""}>
              {g.part && (
                <li className="px-2 pt-2.5 pb-0.5 text-[11px] font-medium tracking-wide text-muted-foreground/80 uppercase group-data-[collapsible=icon]:hidden">
                  {g.part}
                </li>
              )}
              {g.modules.map(({ module: m, index }) => (
                <ModuleItem
                  key={m.id}
                  course={course}
                  module={m}
                  index={index}
                  route={route}
                  open={open.has(m.id)}
                  onToggle={() =>
                    setOpen((s) => {
                      const n = new Set(s)
                      if (n.has(m.id)) n.delete(m.id)
                      else n.add(m.id)
                      return n
                    })
                  }
                />
              ))}
            </Fragment>
          ))}
          <SidebarMenuItem className="mt-1">
            <SidebarMenuButton asChild isActive={route.page === "resources" && route.course === course.id} tooltip="Resources">
              <a href={`#/learn/${course.id}/resources`}>
                <LibraryBigIcon />
                <span>Resources</span>
              </a>
            </SidebarMenuButton>
          </SidebarMenuItem>
        </SidebarMenu>
      </SidebarGroupContent>
    </SidebarGroup>
  )
}

export function AppSidebar({ route }: { route: Route }) {
  const sb = useSandbox()
  const page = route.page
  // only the open course's modules are listed; the others are one link each
  const currentId = routeCourse(route)
  const current = currentId ? getCourse(currentId) : undefined
  const nav = [
    { href: "#/", label: "Catalog", icon: LayoutGridIcon, active: page === "catalog" },
    { href: "#/sandbox", label: "Sandbox", icon: TerminalSquareIcon, active: page === "sandbox", dot: true },
    { href: "#/progress", label: "Progress", icon: BarChart3Icon, active: page === "progress" },
    { href: "#/review", label: "Review", icon: RotateCcwIcon, active: page === "review" },
  ]
  return (
    <Sidebar collapsible="icon">
      <SidebarHeader>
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
      <SidebarContent>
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
                      <StatusDot tone={sb.tone} />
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
                  <SidebarMenuButton asChild isActive={c.id === currentId} tooltip={c.title}>
                    <a href={`#/learn/${c.id}`}>
                      <BookOpenTextIcon />
                      <span title={c.title}>{c.title}</span>
                    </a>
                  </SidebarMenuButton>
                </SidebarMenuItem>
              ))}
            </SidebarMenu>
          </SidebarGroupContent>
        </SidebarGroup>
        {current && <CourseTree key={current.id} course={current} route={route} />}
      </SidebarContent>
      <SidebarRail />
    </Sidebar>
  )
}
