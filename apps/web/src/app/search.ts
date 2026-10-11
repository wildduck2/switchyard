import type { Course, CourseIcon } from "@switchyard/kit/types"

export type SearchKind = "page" | "course" | "module" | "lesson" | "exam"

export interface SearchEntry {
  kind: SearchKind
  title: string
  /** where it sits, shown under the title */
  context: string
  /** more text that matches without being shown */
  text: string
  href: string
  /** which lesson or exam this is, for entries that can be locked */
  at?: { course: string; module: string; lesson?: string }
  /** a course's logo, drawn in place of the kind's icon */
  icon?: CourseIcon
}

const plain = (s: string) => s.replace(/[`*_]/g, "")

/** everything the palette can jump to, in reading order */
export function searchIndex(courses: Course[]): SearchEntry[] {
  const out: SearchEntry[] = [
    { kind: "page", title: "Catalog", context: "All courses", text: "home start", href: "#/" },
    { kind: "page", title: "Sandbox", context: "Runner, pairing and nodes", text: "terminal runner pair reset docker", href: "#/sandbox" },
    { kind: "page", title: "Progress", context: "Scores, export and import", text: "stats export import erase", href: "#/progress" },
    { kind: "page", title: "Review", context: "Missed questions to try again", text: "mistakes wrong practice", href: "#/review" },
  ]
  for (const c of courses) {
    out.push({ kind: "course", title: c.title, context: c.level, text: plain(c.tagline), href: `#/learn/${c.id}`, icon: c.icon })
    out.push({ kind: "page", title: "Resources", context: c.title, text: "links docs reading videos", href: `#/learn/${c.id}/resources` })
    c.modules.forEach((m, i) => {
      if (!m.lessons.some((l) => l.ready)) return
      const where = `Module ${i + 1} · ${m.title}`
      out.push({ kind: "module", title: m.title, context: `${c.title} · Module ${i + 1}`, text: plain(m.outcome), href: `#/learn/${c.id}/${m.id}` })
      for (const l of m.lessons)
        if (l.ready)
          out.push({
            kind: "lesson",
            title: plain(l.title),
            context: where,
            text: plain(l.objective),
            href: `#/learn/${c.id}/${m.id}/${l.id}`,
            at: { course: c.id, module: m.id, lesson: l.id },
          })
      if (m.hasExam)
        out.push({
          kind: "exam",
          title: `Module ${i + 1} exam`,
          context: m.title,
          text: "exam test theory practical",
          href: `#/learn/${c.id}/${m.id}/exam`,
          at: { course: c.id, module: m.id },
        })
    })
  }
  return out
}

const words = (s: string) => s.toLowerCase().split(/\s+/).filter(Boolean)

/** how well one query word fits an entry; 0 means it does not */
function fit(e: SearchEntry, w: string) {
  const title = e.title.toLowerCase()
  if (title.startsWith(w)) return 4
  if (title.split(/[^a-z0-9-]+/).some((t) => t.startsWith(w))) return 3
  if (title.includes(w)) return 2
  if (`${e.context} ${e.text}`.toLowerCase().includes(w)) return 1
  return 0
}

/** entries that match every word of the query, best first, reading order among equals */
export function search(entries: SearchEntry[], query: string, limit = 40): SearchEntry[] {
  const ws = words(query)
  if (!ws.length) return entries.slice(0, limit)
  const scored: { e: SearchEntry; score: number; i: number }[] = []
  entries.forEach((e, i) => {
    let score = 0
    for (const w of ws) {
      const f = fit(e, w)
      if (!f) return
      score += f
    }
    scored.push({ e, score, i })
  })
  return scored
    .sort((a, b) => b.score - a.score || a.i - b.i)
    .slice(0, limit)
    .map((s) => s.e)
}
