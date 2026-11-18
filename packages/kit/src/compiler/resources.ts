import type { Resource, ResourceKind, Source } from "../types"
import { RESOURCE_KINDS } from "../types"
import { ContentError } from "./errors"
import { frontmatter } from "./frontmatter"
import { linkProse, noEmDash } from "./prose"
import { list, type Obj, str, yamlAt } from "./yaml"

function url(v: string, file: string, what: string) {
  if (!/^https:\/\/[^\s/]+\.[^\s]+$/.test(v)) throw new ContentError(file, null, `${what}: "${v}" is not an https:// URL`)
  return v
}

function sources(o: Obj, file: string): Source[] {
  return list(o, "sources").map((s) => {
    if (typeof s === "string") return { title: s.replace(/^https?:\/\/(www\.)?/, ""), url: url(s, file, "source") }
    const so = s as Obj
    return { title: str(so, "title", file, null), url: url(str(so, "url", file, null), file, "source") }
  })
}

export function resources(o: Obj, file: string): Resource[] {
  return list(o, "resources").map((r, i) => {
    if (!r || typeof r !== "object") throw new ContentError(file, null, `resource ${i + 1} must be a mapping with title, url and kind`)
    const ro = r as Obj
    const title = str(ro, "title", file, null)
    const kind = str(ro, "kind", file, null) as ResourceKind
    if (!RESOURCE_KINDS.includes(kind)) throw new ContentError(file, null, `resource "${title}": kind "${kind}" must be one of ${RESOURCE_KINDS.join(", ")}`)
    const note = str(ro, "note", file, null, false) || undefined
    if (note && /\]\(/.test(note)) throw new ContentError(file, null, `resource "${title}": the note is shown inside the link, so it cannot contain links`)
    return { title, url: url(str(ro, "url", file, null), file, `resource "${title}"`), kind, note }
  })
}

export function links(meta: Obj, file: string) {
  const s = sources(meta, file)
  const r = resources(meta, file)
  const seen = new Set<string>()
  for (const l of [...s, ...r]) {
    const k = l.url.replace(/\/$/, "")
    if (seen.has(k)) throw new ContentError(file, null, `link listed twice: ${l.url}`)
    seen.add(k)
  }
  return { sources: s, resources: r }
}

/** a lesson's links from its frontmatter only, for the Resources index */
export function lessonLinks(src: string, file: string): { sources: Source[]; resources: Resource[] } {
  return links(frontmatter(src.replace(/\r\n/g, "\n"), file).meta, file)
}

/** course-wide resources from course.yaml */
export function courseResources(src: string, file: string): Resource[] {
  const r = resources(yamlAt(src, file, 1), file)
  noEmDash(linkProse(r), src, file)
  return r
}
