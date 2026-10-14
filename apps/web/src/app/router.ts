/**
 * Hash routes, so the app deploys as static files anywhere.
 *
 *   #/                                   catalog of courses
 *   #/learn/<course>                     course outline
 *   #/learn/<course>/resources           every link in the course, filterable (?module=&kind=&q=)
 *   #/learn/<course>/<module>            module page
 *   #/learn/<course>/<module>/<lesson>   lesson
 *   #/learn/<course>/<module>/exam       module exam
 *   #/sandbox                            sandbox setup and full terminal
 *   #/progress                           progress, export and reset
 *   #/review                             missed questions to try again
 *
 * Pure: the hook that follows the hash lives in use-route.ts.
 */
import { type AliasMap, resolveLesson, resolveModule } from "@switchyard/kit/aliases"

export type Route =
  | { page: "catalog" }
  | { page: "course"; course: string }
  | { page: "resources"; course: string }
  | { page: "module"; course: string; module: string }
  | { page: "lesson"; course: string; module: string; lesson: string }
  | { page: "exam"; course: string; module: string }
  | { page: "sandbox" }
  | { page: "progress" }
  | { page: "review" }
  | { page: "notfound" }

const withQuery = (h: string, query?: URLSearchParams) => {
  const q = query?.toString()
  return q ? `${h}?${q}` : h
}

/** `redirect` is set for old urls that name another page, like #/resources */
export function parse(hash: string, defaultCourse: string): { route: Route; query: URLSearchParams; redirect?: string } {
  const raw = hash.replace(/^#\/?/, "")
  const [pathPart, q = ""] = raw.split("?")
  const parts = pathPart.split("/").filter(Boolean).map(decodeURIComponent)
  const query = new URLSearchParams(q)
  const [a, b, c, d] = parts
  const n = parts.length
  let route: Route = { page: "notfound" }
  if (!a) route = { page: "catalog" }
  else if (a === "sandbox" && n === 1) route = { page: "sandbox" }
  else if (a === "progress" && n === 1) route = { page: "progress" }
  else if (a === "review" && n === 1) route = { page: "review" }
  else if (a === "resources" && n === 1 && defaultCourse) {
    route = { page: "resources", course: defaultCourse }
    return { route, query, redirect: href(route, query) }
  } else if (a === "learn" && n === 2) route = { page: "course", course: b }
  else if (a === "learn" && n === 3 && c === "resources") route = { page: "resources", course: b }
  else if (a === "learn" && n === 3) route = { page: "module", course: b, module: c }
  else if (a === "learn" && n === 4 && d === "exam") route = { page: "exam", course: b, module: c }
  else if (a === "learn" && n === 4) route = { page: "lesson", course: b, module: c, lesson: d }
  return { route, query }
}

export function href(r: Route, query?: URLSearchParams): string {
  switch (r.page) {
    case "catalog":
      return withQuery("#/", query)
    case "course":
      return withQuery(`#/learn/${r.course}`, query)
    case "resources":
      return withQuery(`#/learn/${r.course}/resources`, query)
    case "module":
      return withQuery(`#/learn/${r.course}/${r.module}`, query)
    case "lesson":
      return withQuery(`#/learn/${r.course}/${r.module}/${r.lesson}`, query)
    case "exam":
      return withQuery(`#/learn/${r.course}/${r.module}/exam`, query)
    case "sandbox":
      return withQuery("#/sandbox", query)
    case "progress":
      return withQuery("#/progress", query)
    case "review":
      return withQuery("#/review", query)
    default:
      return "#/"
  }
}

/** the course a page belongs to, or null for the pages outside every course */
export const routeCourse = (r: Route): string | null => ("course" in r ? r.course : null)

/** which ids exist today */
export interface Known {
  module(course: string, module: string): boolean
  lesson(course: string, module: string, lesson: string): boolean
}

/** the canonical hash for a route whose ids are old aliases, or null when it is already canonical */
export function canonical(route: Route, query: URLSearchParams, map: AliasMap, known: Known): string | null {
  const q = query.toString() ? query : undefined
  switch (route.page) {
    case "module":
    case "exam": {
      if (known.module(route.course, route.module)) return null
      const module = resolveModule(map, route.course, route.module)
      return module ? href({ ...route, module }, q) : null
    }
    case "lesson": {
      if (known.lesson(route.course, route.module, route.lesson)) return null
      const to = resolveLesson(map, route.course, route.module, route.lesson)
      return to ? href({ ...route, ...to }, q) : null
    }
    case "resources": {
      const m = query.get("module")
      if (!m || known.module(route.course, m)) return null
      const module = resolveModule(map, route.course, m)
      if (!module) return null
      const next = new URLSearchParams(query)
      next.set("module", module)
      return href(route, next)
    }
    default:
      return null
  }
}

/** replace the query part of the hash without adding a history entry */
export function setQuery(params: Record<string, string | null | undefined>) {
  const [path, q = ""] = window.location.hash.split("?")
  const sp = new URLSearchParams(q)
  for (const [k, v] of Object.entries(params)) {
    if (v) sp.set(k, v)
    else sp.delete(k)
  }
  const s = sp.toString()
  history.replaceState(null, "", `${path || "#/"}${s ? `?${s}` : ""}`)
}

/** remove the query part of the hash without adding a history entry */
export function clearQuery() {
  const h = window.location.hash.split("?")[0]
  history.replaceState(null, "", h || "#/")
}
