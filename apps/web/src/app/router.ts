/**
 * Hash routes, so the app deploys as static files anywhere.
 *
 *   #/                                   catalog of courses
 *   #/learn/<course>                     course outline
 *   #/learn/<course>/<module>            module page
 *   #/learn/<course>/<module>/<lesson>   lesson
 *   #/learn/<course>/<module>/exam       module exam
 *   #/sandbox                            sandbox setup and full terminal
 *   #/progress                           progress, export and reset
 *   #/resources?module=&kind=&q=         every link in the course, filterable
 */
import { useEffect, useState } from "react"

export type Route =
  | { page: "catalog" }
  | { page: "course"; course: string }
  | { page: "module"; course: string; module: string }
  | { page: "lesson"; course: string; module: string; lesson: string }
  | { page: "exam"; course: string; module: string }
  | { page: "sandbox" }
  | { page: "progress" }
  | { page: "resources" }
  | { page: "notfound" }

export function parse(hash: string): { route: Route; query: URLSearchParams } {
  const raw = hash.replace(/^#\/?/, "")
  const [pathPart, q = ""] = raw.split("?")
  const parts = pathPart.split("/").filter(Boolean).map(decodeURIComponent)
  const query = new URLSearchParams(q)
  const [a, b, c, d] = parts
  let route: Route = { page: "notfound" }
  if (!a) route = { page: "catalog" }
  else if (a === "sandbox" && !b) route = { page: "sandbox" }
  else if (a === "progress" && !b) route = { page: "progress" }
  else if (a === "resources" && !b) route = { page: "resources" }
  else if (a === "learn" && b && !c) route = { page: "course", course: b }
  else if (a === "learn" && b && c && !d) route = { page: "module", course: b, module: c }
  else if (a === "learn" && b && c && d === "exam" && parts.length === 4) route = { page: "exam", course: b, module: c }
  else if (a === "learn" && b && c && d && parts.length === 4) route = { page: "lesson", course: b, module: c, lesson: d }
  return { route, query }
}

export function href(r: Route): string {
  switch (r.page) {
    case "catalog":
      return "#/"
    case "course":
      return `#/learn/${r.course}`
    case "module":
      return `#/learn/${r.course}/${r.module}`
    case "lesson":
      return `#/learn/${r.course}/${r.module}/${r.lesson}`
    case "exam":
      return `#/learn/${r.course}/${r.module}/exam`
    case "sandbox":
      return "#/sandbox"
    case "progress":
      return "#/progress"
    case "resources":
      return "#/resources"
    default:
      return "#/"
  }
}

export function navigate(to: Route | string) {
  const h = typeof to === "string" ? to : href(to)
  if (window.location.hash !== h) window.location.hash = h
}

export function useRoute() {
  const [state, setState] = useState(() => parse(window.location.hash))
  useEffect(() => {
    const on = () => {
      setState(parse(window.location.hash))
      window.scrollTo({ top: 0 })
    }
    window.addEventListener("hashchange", on)
    return () => window.removeEventListener("hashchange", on)
  }, [])
  return state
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
