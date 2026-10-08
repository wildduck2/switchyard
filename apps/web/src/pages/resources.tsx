import { LibraryBigIcon, LockIcon, SearchIcon, XIcon } from "lucide-react"
import { useDeferredValue, useMemo, useState } from "react"

import { setQuery } from "@/app/router"
import { cn } from "@/lib/utils"
import { Button } from "@/ui/button"
import { Input } from "@/ui/input"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/ui/select"
import { Skeleton } from "@/ui/skeleton"
import { getCourse, moduleNumber, useResources } from "@/content"
import { RESOURCE_KINDS, type Course, type Resource, type ResourceIndex, type ResourceKind } from "@switchyard/kit/types"
import { domain, KINDS, ResourceRow } from "@/blocks/resources"
import { useLessonLocked } from "@/progress/gating"
import { NotFound } from "./not-found"

type Entry = Resource & { source?: boolean }
interface LessonGroup {
  module: string
  lesson: string
  title: string
  entries: Entry[]
}

const ALL = "all"

function matches(e: Entry, q: string, kind: string) {
  if (kind !== ALL && e.kind !== kind) return false
  if (!q) return true
  const hay = `${e.title} ${e.note ?? ""} ${domain(e.url)}`.toLowerCase()
  return q
    .toLowerCase()
    .split(/\s+/)
    .filter(Boolean)
    .every((w) => hay.includes(w))
}

function groups(course: Course, index: ResourceIndex): LessonGroup[] {
  const order = new Map<string, number>()
  course.modules.forEach((m, mi) => {
    m.lessons.forEach((l, li) => {
      order.set(`${m.id}/${l.id}`, mi * 1000 + li)
    })
  })
  return index.lessons
    .map((l) => {
      const title = course.modules.find((m) => m.id === l.module)?.lessons.find((x) => x.id === l.lesson)?.title ?? l.lesson
      const entries: Entry[] = [...l.resources, ...l.sources.map((s) => ({ ...s, kind: "docs" as const, source: true }))]
      return { module: l.module, lesson: l.lesson, title, entries }
    })
    .sort((a, b) => (order.get(`${a.module}/${a.lesson}`) ?? 0) - (order.get(`${b.module}/${b.lesson}`) ?? 0))
}

function Library({ course, index, query }: { course: Course; index: ResourceIndex; query: URLSearchParams }) {
  const [q, setQ] = useState(query.get("q") ?? "")
  const [kind, setKind] = useState<string>(query.get("kind") ?? ALL)
  const [mod, setMod] = useState<string>(query.get("module") ?? ALL)
  const dq = useDeferredValue(q.trim())

  const all = useMemo(() => groups(course, index), [course, index])
  const general = index.general
  const modulesWithLinks = course.modules.filter((m) => all.some((g) => g.module === m.id))

  const counts = useMemo(() => {
    const c: Partial<Record<ResourceKind, number>> = {}
    const seen = new Set<string>()
    for (const e of [...general, ...all.flatMap((g) => (mod === ALL || g.module === mod ? g.entries : []))]) {
      if (seen.has(e.url)) continue
      seen.add(e.url)
      c[e.kind] = (c[e.kind] ?? 0) + 1
    }
    return c
  }, [all, general, mod])
  const total = Object.values(counts).reduce((a, b) => a + (b ?? 0), 0)

  const update = (patch: { q?: string; kind?: string; module?: string }) => {
    if (patch.q !== undefined) setQ(patch.q)
    if (patch.kind !== undefined) setKind(patch.kind)
    if (patch.module !== undefined) setMod(patch.module)
    setQuery({
      q: (patch.q ?? q).trim() || null,
      kind: (patch.kind ?? kind) === ALL ? null : (patch.kind ?? kind),
      module: (patch.module ?? mod) === ALL ? null : (patch.module ?? mod),
    })
  }

  const shownGeneral = mod === ALL ? general.filter((e) => matches(e, dq, kind)) : []
  const shown = all
    .filter((g) => mod === ALL || g.module === mod)
    .map((g) => ({ ...g, entries: g.entries.filter((e) => matches(e, dq, kind)) }))
    .filter((g) => g.entries.length)
  const byModule = modulesWithLinks.map((m) => ({ m, lessons: shown.filter((g) => g.module === m.id) })).filter((x) => x.lessons.length)
  const nothing = !shownGeneral.length && !byModule.length
  const filtered = !!dq || kind !== ALL || mod !== ALL

  return (
    <div className="flex flex-col gap-8">
      <div className="sticky top-0 z-10 -mx-5 flex flex-col gap-3 border-b bg-background/85 px-5 py-3 backdrop-blur md:-mx-8 md:px-8">
        <div className="flex flex-col gap-2 sm:flex-row">
          <div className="relative flex-1">
            <SearchIcon className="pointer-events-none absolute start-3 top-1/2 size-4 -translate-y-1/2 text-muted-foreground" />
            <Input
              value={q}
              onChange={(e) => update({ q: e.target.value })}
              placeholder="Search titles, notes and sites"
              aria-label="Search resources"
              className="ps-9"
            />
          </div>
          <Select value={mod} onValueChange={(v) => update({ module: v })}>
            <SelectTrigger className="w-full sm:w-72" aria-label="Module">
              <SelectValue />
            </SelectTrigger>
            <SelectContent align="end">
              <SelectItem value={ALL}>All modules</SelectItem>
              {modulesWithLinks.map((m) => (
                <SelectItem key={m.id} value={m.id}>
                  {moduleNumber(course, m.id)}. {m.title}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        </div>
        <fieldset className="flex flex-wrap gap-1.5" aria-label="Kind">
          <Chip active={kind === ALL} onClick={() => update({ kind: ALL })}>
            All <span className="text-muted-foreground tabular-nums">{total}</span>
          </Chip>
          {RESOURCE_KINDS.filter((k) => counts[k]).map((k) => {
            const K = KINDS[k]
            return (
              <Chip key={k} active={kind === k} onClick={() => update({ kind: kind === k ? ALL : k })}>
                <K.icon className="size-3.5" />
                {K.plural} <span className="text-muted-foreground tabular-nums">{counts[k]}</span>
              </Chip>
            )
          })}
        </fieldset>
      </div>

      {nothing && (
        <div className="flex flex-col items-center gap-3 rounded-xl border border-dashed px-6 py-14 text-center">
          <SearchIcon className="size-6 text-muted-foreground" />
          <p className="font-medium">Nothing matches</p>
          <p className="max-w-sm text-sm text-muted-foreground">Try fewer words, another kind, or all modules.</p>
          {filtered && (
            <Button variant="outline" size="sm" onClick={() => update({ q: "", kind: ALL, module: ALL })}>
              <XIcon />
              Clear filters
            </Button>
          )}
        </div>
      )}

      {shownGeneral.length > 0 && (
        <section className="flex flex-col gap-3">
          <div>
            <h2 className="text-lg font-semibold tracking-tight">Start here</h2>
            <p className="text-sm text-muted-foreground">Good company for the whole course.</p>
          </div>
          <div className="grid gap-2 lg:grid-cols-2">
            {shownGeneral.map((r) => (
              <ResourceRow key={r.url} r={r} />
            ))}
          </div>
        </section>
      )}

      {byModule.map(({ m, lessons }) => (
        <section key={m.id} className="flex flex-col gap-4">
          <div className="flex items-baseline justify-between gap-3 border-b pb-2">
            <h2 className="text-lg font-semibold tracking-tight">
              <span className="me-2 text-muted-foreground tabular-nums">{moduleNumber(course, m.id)}.</span>
              {m.title}
            </h2>
            <a
              href={`#/learn/${course.id}/${m.id}`}
              className="shrink-0 text-sm text-muted-foreground underline-offset-4 hover:text-foreground hover:underline"
            >
              Open module
            </a>
          </div>
          {lessons.map((g) => {
            const further = g.entries.filter((e) => !e.source)
            const docs = g.entries.filter((e) => e.source)
            return (
              <div key={g.lesson} className="flex flex-col gap-2">
                <LessonHeading course={course} module={g.module} lesson={g.lesson} title={g.title} />
                {further.length > 0 && (
                  <div className="grid gap-2 lg:grid-cols-2">
                    {further.map((r) => (
                      <ResourceRow key={r.url} r={r} />
                    ))}
                  </div>
                )}
                {docs.length > 0 && (
                  <ul className="flex flex-wrap gap-x-4 gap-y-1 text-sm">
                    <li className="text-muted-foreground">Built on:</li>
                    {docs.map((d) => (
                      <li key={d.url}>
                        <a
                          href={d.url}
                          target="_blank"
                          rel="noreferrer"
                          className="text-muted-foreground underline underline-offset-4 decoration-border hover:text-foreground"
                        >
                          {d.title}
                        </a>
                      </li>
                    ))}
                  </ul>
                )}
              </div>
            )
          })}
        </section>
      ))}
    </div>
  )
}

function Chip({ active, onClick, children }: { active: boolean; onClick: () => void; children: React.ReactNode }) {
  return (
    <button
      type="button"
      onClick={onClick}
      aria-pressed={active}
      className={cn(
        "inline-flex h-7 items-center gap-1.5 rounded-full border px-3 text-xs font-medium transition-colors",
        active ? "border-foreground/80 bg-foreground text-background [&_span]:text-background/70" : "bg-card text-foreground hover:bg-accent",
      )}
    >
      {children}
    </button>
  )
}

function CourseLibrary({ course, query }: { course: Course; query: URLSearchParams }) {
  const state = useResources(course.id)
  if (state.status === "loading")
    return (
      <div className="flex flex-col gap-3">
        <Skeleton className="h-10 w-full" />
        <Skeleton className="h-20 w-full" />
        <Skeleton className="h-20 w-full" />
      </div>
    )
  if (state.status !== "ready") return <p className="text-sm text-muted-foreground">Could not load the resources.</p>
  return <Library course={course} index={state.data} query={query} />
}

/**
 * The lesson a group of links came from.
 *
 * The links themselves are external and always usable — that is the point of this page — but the
 * heading goes to a lesson that may still be shut, so it stops being a link when it is. The reading
 * stays available either way, which is why the group is still shown.
 */
function LessonHeading({ course, module, lesson, title }: { course: Course; module: string; lesson: string; title: string }) {
  const locked = useLessonLocked(course, module, lesson)
  if (locked)
    return (
      <span className="flex w-fit items-center gap-1.5 text-sm font-semibold text-muted-foreground" title="This lesson is not open yet">
        <LockIcon className="size-3.5" />
        {title}
      </span>
    )
  return (
    <a href={`#/learn/${course.id}/${module}/${lesson}`} className="w-fit text-sm font-semibold underline-offset-4 hover:underline">
      {title}
    </a>
  )
}

export function ResourcesPage({ courseId, query }: { courseId: string; query: URLSearchParams }) {
  const course = getCourse(courseId)
  if (!course) return <NotFound />
  return (
    <div className="mx-auto flex w-full max-w-5xl flex-col gap-6 px-5 py-10 md:px-8">
      <header className="flex flex-col gap-2">
        <div className="flex items-center gap-2 text-sm text-muted-foreground">
          <LibraryBigIcon className="size-4" />
          <a href={`#/learn/${course.id}`} className="hover:text-foreground">
            {course.title}
          </a>
        </div>
        <h1 className="text-3xl font-semibold tracking-tight">Resources</h1>
        <p className="max-w-2xl text-muted-foreground">
          Every link in {course.title} in one place: the docs each lesson is built on, plus guides, talks, hands-on labs, specs and tools picked to take you
          further.
        </p>
      </header>
      <CourseLibrary course={course} query={query} />
    </div>
  )
}
