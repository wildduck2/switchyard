/**
 * Scaffold courses/<id> from template/course: a draft course with one module, one lesson
 * and an exam, which `switchyard check` accepts as it is.
 */
import fs from "node:fs/promises"
import path from "node:path"

import { findRoot } from "./fs"

const TEMPLATE = path.join(import.meta.dir, "../template/course")

/** "git-basics" → "Git Basics" */
const titleOf = (id: string) =>
  id
    .split("-")
    .filter(Boolean)
    .map((w) => w[0].toUpperCase() + w.slice(1))
    .join(" ")

/** copy the template into courses/<id>, filling in __ID__ and __TITLE__; returns the new folder */
export async function newCourse(id: string | undefined, opts: { root?: string; log?: (s: string) => void } = {}): Promise<string> {
  const log = opts.log ?? console.log
  if (!id || !/^[a-z][a-z0-9-]*$/.test(id))
    throw new Error(`"${id ?? ""}" is not a course id: use lowercase letters, digits and dashes, starting with a letter`)
  const root = opts.root ?? findRoot(process.cwd())
  const dir = path.join(root, "courses", id)
  if (await fs.exists(dir)) throw new Error(`courses/${id} already exists`)

  const files = (await fs.readdir(TEMPLATE, { recursive: true, withFileTypes: true })).filter((f) => f.isFile())
  for (const f of files) {
    const from = path.join(f.parentPath, f.name)
    const to = path.join(dir, path.relative(TEMPLATE, from))
    await fs.mkdir(path.dirname(to), { recursive: true })
    const text = await fs.readFile(from, "utf8")
    await fs.writeFile(to, text.replaceAll("__ID__", id).replaceAll("__TITLE__", titleOf(id)))
  }

  log(`Created courses/${id} as a draft. Next:
  1. bun install, to link the new workspace
  2. bun run dev: the course shows in the catalog while it is a draft
  3. edit courses/${id}/course.yaml: title, sandbox, modules and lessons
  4. bun run check validates every lesson and exam`)
  return dir
}
