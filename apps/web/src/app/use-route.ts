import { useEffect, useState } from "react"

import { aliasMap, courses, known } from "@/content"
import { canonical, parse } from "./router"

/** parse the hash; old urls are replaced with their current form, without a history entry */
function current() {
  const course = courses[0]?.id ?? ""
  let parsed = parse(window.location.hash, course)
  // at most two steps: #/resources?module=m03 → the course's resources → the current module id
  for (let i = 0; i < 2; i++) {
    const to = parsed.redirect ?? canonical(parsed.route, parsed.query, aliasMap, known)
    if (!to) break
    history.replaceState(null, "", to)
    parsed = parse(to, course)
  }
  return parsed
}

export function useRoute() {
  const [state, setState] = useState(current)
  useEffect(() => {
    const on = () => {
      setState(current())
      window.scrollTo({ top: 0 })
    }
    window.addEventListener("hashchange", on)
    return () => window.removeEventListener("hashchange", on)
  }, [])
  return state
}
