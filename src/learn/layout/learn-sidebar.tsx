import { BarChart3Icon, ChevronRightIcon, CloudIcon, FileCheck2Icon, HomeIcon, LibraryBigIcon, TerminalSquareIcon } from "lucide-react"
import { useEffect, useState } from "react"

import { Logo } from "@/app/logo"
import type { Route } from "@/app/router"
import { cn } from "@/lib/utils"
import {
  Sidebar,
  SidebarContent,
  SidebarFooter,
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
import { courses, examKey, lessonKey } from "../content"
import { examPassed, useProgress } from "../engine/progress"
import type { Course, Module } from "../engine/types"
import { StatusDot, useSandbox } from "../components/sandbox-status"
import { StatusIcon, useLessonStatus, useModuleProgress } from "../components/status"

function LessonLink({ course, module, lesson, active }: { course: Course; module: Module; lesson: Module["lessons"][number]; active: boolean }) {
  const status = useLessonStatus(lessonKey(course.id, module.id, lesson.id), lesson.ready)
  if (!lesson.ready)
    return (
      <SidebarMenuSubItem>
        <SidebarMenuSubButton aria-disabled className="cursor-default text-muted-foreground/70 hover:bg-transparent" title="Coming soon">
          <StatusIcon status="planned" />
          <span>{lesson.title}</span>
        </SidebarMenuSubButton>
      </SidebarMenuSubItem>
    )
  return (
    <SidebarMenuSubItem>
      <SidebarMenuSubButton asChild isActive={active}>
        <a href={`#/learn/${course.id}/${module.id}/${lesson.id}`}>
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

function ModuleItem({ course, module, index, route, open, onToggle }: { course: Course; module: Module; index: number; route: Route; open: boolean; onToggle: () => void }) {
  const p = useModuleProgress(course, module)
  const here = route.area === "learn" && "module" in route && route.course === course.id && route.module === module.id
  const planned = p.ready === 0
  return (
    <SidebarMenuItem>
      <SidebarMenuButton onClick={onToggle} isActive={here && route.page === "module"} aria-expanded={open} tooltip={module.title} className="pe-12">
        <ChevronRightIcon className={cn("!size-3.5 text-muted-foreground transition-transform duration-200", open && "rotate-90")} />
        <span className={cn("truncate", planned && "text-muted-foreground")}>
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
            <LessonLink key={l.id} course={course} module={module} lesson={l} active={route.area === "learn" && route.page === "lesson" && here && route.lesson === l.id} />
          ))}
          {module.hasExam && <ExamLink course={course} module={module} active={route.area === "learn" && route.page === "exam" && here} />}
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
  const current = route.area === "learn" && "module" in route && route.course === course.id ? route.module : null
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
          {course.modules.map((m, i) => (
            <ModuleItem
              key={m.id}
              course={course}
              module={m}
              index={i}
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
        </SidebarMenu>
      </SidebarGroupContent>
    </SidebarGroup>
  )
}

export function LearnSidebar({ route }: { route: Route }) {
  const sb = useSandbox()
  const page = route.area === "learn" ? route.page : null
  const nav = [
    { href: "#/", label: "Home", icon: HomeIcon, active: page === "home" },
    { href: "#/sandbox", label: "Sandbox", icon: TerminalSquareIcon, active: page === "sandbox", dot: true },
    { href: "#/progress", label: "Progress", icon: BarChart3Icon, active: page === "progress" },
    { href: "#/resources", label: "Resources", icon: LibraryBigIcon, active: page === "resources" },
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
        {courses.map((c) => (
          <CourseTree key={c.id} course={c} route={route} />
        ))}
        <SidebarGroup>
          <SidebarGroupLabel>Explore</SidebarGroupLabel>
          <SidebarGroupContent>
            <SidebarMenu>
              <SidebarMenuItem>
                <SidebarMenuButton asChild tooltip="Cloud simulator">
                  <a href="#/sim/overview">
                    <CloudIcon />
                    <span>Cloud simulator</span>
                  </a>
                </SidebarMenuButton>
              </SidebarMenuItem>
            </SidebarMenu>
          </SidebarGroupContent>
        </SidebarGroup>
      </SidebarContent>
      <SidebarFooter className="group-data-[collapsible=icon]:hidden">
        <a href="#/sandbox" className="flex items-start gap-2.5 rounded-lg border bg-sidebar-accent/40 px-3 py-2.5 transition-colors hover:bg-sidebar-accent">
          <StatusDot tone={sb.tone} className="mt-1.5" />
          <span className="min-w-0">
            <span className="block text-sm font-medium">{sb.label}</span>
            <span className="line-clamp-2 block text-xs text-muted-foreground">{sb.detail}</span>
          </span>
        </a>
      </SidebarFooter>
      <SidebarRail />
    </Sidebar>
  )
}
