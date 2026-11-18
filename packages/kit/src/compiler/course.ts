import type { Course, CourseIcon, LessonRef, Module } from "../types"
import { ContentError } from "./errors"
import type { LessonHead } from "./lesson"
import { courseProse, noEmDash } from "./prose"
import { mergeSandbox, type ProfileLimits, parseSandboxSpec } from "./sandbox"
import { list, type Obj, str, texts, yamlAt } from "./yaml"

/** ids a module or lesson cannot take, because routes use them */
export const RESERVED = { module: ["resources"], lesson: ["exam"] } as const

const SLUG = /^[a-z0-9][a-z0-9-]*$/

/** every icon the site can draw; `satisfies` fails the build when the two lists part */
const ICONS = {
  c: true,
  code: true,
  docker: true,
  git: true,
  kafka: true,
  kubernetes: true,
  linux: true,
  nginx: true,
  postgresql: true,
  redis: true,
  rust: true,
  "system-design": true,
  typescript: true,
} satisfies Record<CourseIcon, true>

function icon(v: string, file: string): CourseIcon {
  if (!Object.hasOwn(ICONS, v)) throw new ContentError(file, null, `icon must be one of ${Object.keys(ICONS).join(", ")}, not "${v}"`)
  return v as CourseIcon
}

function slug(v: string, what: string, file: string) {
  if (!SLUG.test(v)) throw new ContentError(file, null, `${what} "${v}" must be lowercase letters, digits and dashes`)
  return v
}

/** module id → its number in the outline, read ahead of the lessons so their [[module]] references can be expanded */
export function moduleNumbers(src: string, file: string): Map<string, number> {
  const ids = list(yamlAt(src, file, 1), "modules").map((m) => (m && typeof m === "object" ? (m as Obj).id : undefined))
  return new Map(ids.flatMap((id, i) => (typeof id === "string" ? [[id, i + 1] as const] : [])))
}

/**
 * Course outline. `heads` has one entry per lesson file that exists ("<module>/<lesson>"),
 * `exams` the modules with an exam file, and `profiles` the sandbox profiles in the repo.
 */
export function compileCourse(src: string, file: string, heads: ReadonlyMap<string, LessonHead>, exams: ReadonlySet<string>, profiles: ProfileLimits): Course {
  const o = yamlAt(src, file, 1)
  const status = o.status ?? "published"
  if (status !== "draft" && status !== "published") throw new ContentError(file, null, `status must be draft or published, not "${String(status)}"`)
  const order = o.order ?? 100
  if (typeof order !== "number" || !Number.isFinite(order)) throw new ContentError(file, null, `order must be a number`)
  const sandbox = mergeSandbox(null, parseSandboxSpec(o.sandbox, file, null), profiles, file, null)

  const moduleIds = new Set<string>()
  const modules: Module[] = list(o, "modules").map((m) => {
    const mo = m as Obj
    const mid = slug(str(mo, "id", file, null), "module id", file)
    if ((RESERVED.module as readonly string[]).includes(mid)) throw new ContentError(file, null, `module id "${mid}" is reserved`)
    if (moduleIds.has(mid)) throw new ContentError(file, null, `module "${mid}" is listed twice`)
    moduleIds.add(mid)
    const msandbox = mergeSandbox(sandbox, parseSandboxSpec(mo.sandbox, file, null), profiles, file, null)
    const lessonIds = new Set<string>()
    const lessons: LessonRef[] = list(mo, "lessons").map((l) => {
      const lo = l as Obj
      const id = slug(str(lo, "id", file, null), "lesson id", file)
      if ((RESERVED.lesson as readonly string[]).includes(id)) throw new ContentError(file, null, `lesson id "${id}" is reserved`)
      if (lessonIds.has(id)) throw new ContentError(file, null, `lesson "${id}" is listed twice in module "${mid}"`)
      lessonIds.add(id)
      const head = heads.get(`${mid}/${id}`)
      return {
        id,
        title: str(lo, "title", file, null),
        objective: str(lo, "objective", file, null, false),
        ready: !!head,
        minutes: head?.minutes,
        aliases: texts(lo, "aliases", file, null).map((a) => {
          for (const part of a.split("/")) slug(part, "lesson alias", file)
          return a
        }),
        sandbox: mergeSandbox(msandbox, head?.sandbox, profiles, file, null),
      }
    })
    const part = str(mo, "part", file, null, false) || undefined
    return {
      id: mid,
      title: str(mo, "title", file, null),
      outcome: str(mo, "outcome", file, null, false),
      ...(part ? { part } : {}),
      aliases: texts(mo, "aliases", file, null).map((a) => slug(a, "module alias", file)),
      sandbox: msandbox,
      lessons,
      hasExam: exams.has(mid),
    }
  })
  checkAliases(modules, file)

  const course: Course = {
    id: str(o, "id", file, null),
    title: str(o, "title", file, null),
    icon: icon(str(o, "icon", file, null), file),
    status,
    order,
    tagline: str(o, "tagline", file, null, false),
    description: str(o, "description", file, null, false),
    level: str(o, "level", file, null, false),
    tags: texts(o, "tags", file, null),
    sandbox,
    modules,
  }
  noEmDash(courseProse(course), src, file)
  return course
}

/** an alias may not shadow a real id, and may lead to one place only */
function checkAliases(modules: Module[], file: string) {
  const moduleIds = new Set(modules.map((m) => m.id))
  const lessonKeys = new Set(modules.flatMap((m) => m.lessons.map((l) => `${m.id}/${l.id}`)))
  const seen = new Set<string>()
  const once = (key: string, alias: string) => {
    if (seen.has(key)) throw new ContentError(file, null, `alias "${alias}" is listed twice`)
    seen.add(key)
  }
  for (const m of modules) {
    for (const a of m.aliases) {
      if (moduleIds.has(a)) throw new ContentError(file, null, `alias "${a}" of module "${m.id}" collides with a module id`)
      once(`module:${a}`, a)
    }
    for (const l of m.lessons) {
      for (const a of l.aliases) {
        const key = a.includes("/") ? a : `${m.id}/${a}`
        if (lessonKeys.has(key)) throw new ContentError(file, null, `alias "${a}" of lesson "${m.id}/${l.id}" collides with a lesson`)
        once(`lesson:${key}`, a)
      }
    }
  }
}
