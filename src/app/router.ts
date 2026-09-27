/**
 * Hash routes, so the app deploys as static files anywhere.
 *
 *   #/                                   learn home
 *   #/learn/<course>                     course outline
 *   #/learn/<course>/<module>            module page
 *   #/learn/<course>/<module>/<lesson>   lesson
 *   #/learn/<course>/<module>/exam       module exam
 *   #/sandbox                            sandbox setup and full terminal
 *   #/progress                           progress, export and reset
 *   #/resources?module=&kind=&q=         every link in the course, filterable
 *   #/sim/<page>                         cloud simulator dashboard
 */
import { useEffect, useState } from "react"

export type SimPage = "overview" | "traffic" | "deployments" | "autoscaling" | "cluster" | "resilience"

export type Route =
  | { area: "learn"; page: "home" }
  | { area: "learn"; page: "course"; course: string }
  | { area: "learn"; page: "module"; course: string; module: string }
  | { area: "learn"; page: "lesson"; course: string; module: string; lesson: string }
  | { area: "learn"; page: "exam"; course: string; module: string }
  | { area: "learn"; page: "sandbox" }
  | { area: "learn"; page: "progress" }
  | { area: "learn"; page: "resources" }
  | { area: "learn"; page: "notfound" }
  | { area: "sim"; page: SimPage }

const SIM_PAGES: SimPage[] = ["overview", "traffic", "deployments", "autoscaling", "cluster", "resilience"]

export function parse(hash: string): { route: Route; query: URLSearchParams } {
  const raw = hash.replace(/^#\/?/, "")
  const [pathPart, q = ""] = raw.split("?")
  const parts = pathPart.split("/").filter(Boolean).map(decodeURIComponent)
  const query = new URLSearchParams(q)
  const [a, b, c, d] = parts
  let route: Route = { area: "learn", page: "notfound" }
  if (!a) route = { area: "learn", page: "home" }
  else if (a === "sim") route = { area: "sim", page: SIM_PAGES.includes(b as SimPage) ? (b as SimPage) : "overview" }
  else if (a === "sandbox") route = { area: "learn", page: "sandbox" }
  else if (a === "progress") route = { area: "learn", page: "progress" }
  else if (a === "resources") route = { area: "learn", page: "resources" }
  else if (a === "learn" && b && !c) route = { area: "learn", page: "course", course: b }
  else if (a === "learn" && b && c && !d) route = { area: "learn", page: "module", course: b, module: c }
  else if (a === "learn" && b && c && d === "exam") route = { area: "learn", page: "exam", course: b, module: c }
  else if (a === "learn" && b && c && d) route = { area: "learn", page: "lesson", course: b, module: c, lesson: d }
  // old simulator links (#/overview, #/traffic…) still work
  else if (SIM_PAGES.includes(a as SimPage)) route = { area: "sim", page: a as SimPage }
  return { route, query }
}

export function href(r: Route): string {
  if (r.area === "sim") return `#/sim/${r.page}`
  switch (r.page) {
    case "home":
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
