/**
 * The lessons whose output was written before it could be run, because the machine they run on does
 * not exist yet. unverified.md lists them, a lesson leaves the list once its output has been
 * captured and its tasks passed, and a course with anything on the list cannot be published.
 */
import { readFileSync } from "node:fs"
import { join } from "node:path"

type Course = { status?: string; modules?: { id: string; lessons?: { id: string }[] }[] }

/** the `- module/lesson` lines of the list, without what a line says about why */
export function listed(manifest: string): string[] {
  return [...manifest.matchAll(/^- ([a-z0-9-]+\/[a-z0-9-]+)/gm)].map((m) => m[1] as string)
}

/** what is wrong with the list in this course's folder, or nothing */
export function check(dir: string): string[] {
  const course = Bun.YAML.parse(readFileSync(join(dir, "course.yaml"), "utf8")) as Course
  const lessons = new Set((course.modules ?? []).flatMap((m) => (m.lessons ?? []).map((l) => `${m.id}/${l.id}`)))
  const list = listed(readFileSync(join(dir, "unverified.md"), "utf8"))
  const errors = list.filter((l) => !lessons.has(l)).map((l) => `unverified.md names ${l}, which is not in course.yaml`)
  if (course.status === "published") {
    errors.push(...list.filter((l) => lessons.has(l)).map((l) => `status is published but ${l} has not been run`))
  }
  return errors
}
