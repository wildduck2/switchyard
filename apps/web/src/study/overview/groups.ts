/**
 * Roll the flat study data up into course > module groups with per-kind counts, for the overview
 * cards on general pages. Keyed off the stored ids alone (no content tree), so it is pure and
 * testable; the panel maps ids to titles and orders courses by the catalog. A course or module with
 * no items is left out -- the overview shows only what the learner has actually added.
 */
import type { Bookmark, Highlight, Note } from "../store"

export interface StudyCounts {
  notes: number
  highlights: number
  bookmarks: number
}

export interface ModuleGroup {
  course: string
  module: string
  counts: StudyCounts
}

export interface CourseGroup {
  course: string
  counts: StudyCounts
  modules: ModuleGroup[]
}

interface StudyData {
  notes: { byLesson: Record<string, Note> }
  highlights: Record<string, Highlight[]>
  bookmarks: Bookmark[]
}

const zero = (): StudyCounts => ({ notes: 0, highlights: 0, bookmarks: 0 })

export function overviewGroups(data: StudyData): CourseGroup[] {
  const modules = new Map<string, ModuleGroup>()
  const ensure = (course: string, module: string): ModuleGroup => {
    const key = `${course}/${module}`
    let g = modules.get(key)
    if (!g) {
      g = { course, module, counts: zero() }
      modules.set(key, g)
    }
    return g
  }

  for (const key of Object.keys(data.notes.byLesson)) {
    const [c, m] = key.split("/")
    if (c && m) ensure(c, m).counts.notes++
  }
  for (const [key, list] of Object.entries(data.highlights)) {
    const [c, m] = key.split("/")
    if (c && m && list.length) ensure(c, m).counts.highlights += list.length
  }
  for (const b of data.bookmarks) ensure(b.course, b.module).counts.bookmarks++

  const courses = new Map<string, CourseGroup>()
  for (const g of modules.values()) {
    let cg = courses.get(g.course)
    if (!cg) {
      cg = { course: g.course, counts: zero(), modules: [] }
      courses.set(g.course, cg)
    }
    cg.modules.push(g)
    cg.counts.notes += g.counts.notes
    cg.counts.highlights += g.counts.highlights
    cg.counts.bookmarks += g.counts.bookmarks
  }

  const result = [...courses.values()].sort((a, b) => a.course.localeCompare(b.course))
  for (const cg of result) cg.modules.sort((a, b) => a.module.localeCompare(b.module))
  return result
}
