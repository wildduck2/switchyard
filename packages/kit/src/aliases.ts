/**
 * Old module and lesson ids keep working after a rename: course.yaml lists them as
 * `aliases`, routes redirect through them and saved progress moves to the new keys.
 */
import type { Course } from "./types"

export interface AliasMap {
  /** "<course>/<old module>" → "<course>/<module>" */
  modules: Map<string, string>
  /** "<course>/<old module>/<old lesson>" → "<course>/<module>/<lesson>" */
  lessons: Map<string, string>
}

export function buildAliasMap(courses: readonly Pick<Course, "id" | "modules">[]): AliasMap {
  const map: AliasMap = { modules: new Map(), lessons: new Map() }
  for (const c of courses) {
    for (const m of c.modules) {
      for (const a of m.aliases) {
        map.modules.set(`${c.id}/${a}`, `${c.id}/${m.id}`)
        for (const l of m.lessons) map.lessons.set(`${c.id}/${a}/${l.id}`, `${c.id}/${m.id}/${l.id}`)
      }
      for (const l of m.lessons) {
        const to = `${c.id}/${m.id}/${l.id}`
        for (const x of l.aliases) {
          if (x.includes("/")) map.lessons.set(`${c.id}/${x}`, to)
          else for (const mid of [m.id, ...m.aliases]) map.lessons.set(`${c.id}/${mid}/${x}`, to)
        }
      }
    }
  }
  return map
}

export interface ProgressShape {
  lessons: Record<string, unknown>
  exams: Record<string, unknown>
  last?: string
}

/** entries under an old key move to the new one when nothing is saved there yet; null when nothing moved */
function move(rec: Record<string, unknown>, to: Map<string, string>) {
  let out: Record<string, unknown> | null = null
  for (const [key, value] of Object.entries(rec)) {
    const target = to.get(key)
    if (!target || target in (out ?? rec)) continue
    out ??= { ...rec }
    out[target] = value
    delete out[key]
  }
  return out
}

/** move progress kept under old keys; a key only moves when its target is empty. Returns the same object when nothing moved. */
export function migrateProgress<T extends ProgressShape>(s: T, map: AliasMap): T {
  const lessons = move(s.lessons, map.lessons)
  const exams = move(s.exams, map.modules)
  const last = s.last && map.lessons.get(s.last)
  if (!lessons && !exams && !last) return s
  return { ...s, lessons: lessons ?? s.lessons, exams: exams ?? s.exams, ...(last ? { last } : {}) }
}

/** the current id of a module, from an old one */
export function resolveModule(map: AliasMap, course: string, module: string): string | null {
  const to = map.modules.get(`${course}/${module}`)
  return to ? to.slice(course.length + 1) : null
}

/** the current module and lesson ids, from old ones */
export function resolveLesson(map: AliasMap, course: string, module: string, lesson: string): { module: string; lesson: string } | null {
  const to = map.lessons.get(`${course}/${module}/${lesson}`)
  if (!to) return null
  const [, m, l] = to.split("/")
  return { module: m, lesson: l }
}
