/**
 * Vite plugin for course content.
 *
 *   courses/<course>/course.yaml                   outline: modules and lessons
 *   courses/<course>/modules/<module>/<lesson>.md  lesson (Markdown + interactive blocks)
 *   courses/<course>/modules/<module>/exam.yaml    module exam
 *
 * `import { courses, loadLesson, loadExam } from "virtual:courses"` gives the outlines and
 * lazy loaders; each lesson and exam is compiled at build time into its own chunk, and
 * content errors fail the build with the file and line.
 */
import fs from "node:fs"
import path from "node:path"
import type { Plugin } from "vite"

import { compileCourse, compileExam, compileLesson, courseResources, expandIncludes, type LessonHead, lessonHead, lessonLinks, type ProfileLimits } from "@switchyard/kit/compiler"
import { readProfiles } from "@switchyard/kit/fs"
import type { Course } from "@switchyard/kit/types"
import { DIAGRAM_NAMES } from "../../../courses/docker/diagrams/names.ts"

const VIRTUAL = "virtual:courses"
const RESOLVED = "\0virtual:courses"
const VIRTUAL_RES = "virtual:course-resources"
const RESOLVED_RES = "\0virtual:course-resources"

export function courses(opts: { dir?: string } = {}): Plugin {
  let root = process.cwd()
  let dir = ""
  let profiles: ProfileLimits = new Map()
  /** compiled outlines by course id, so a lesson can find its effective sandbox */
  const outlines = new Map<string, Course>()
  const isContent = (id: string) => id.startsWith(dir + path.sep) || id.startsWith(dir + "/")

  type Found = { id: string; file: string; lessons: Map<string, LessonHead & { file: string }>; exams: Map<string, string> }
  function scan() {
    const list: Found[] = []
    if (!fs.existsSync(dir)) return list
    for (const c of fs.readdirSync(dir, { withFileTypes: true })) {
      if (!c.isDirectory()) continue
      const cdir = path.join(dir, c.name)
      const file = path.join(cdir, "course.yaml")
      if (!fs.existsSync(file)) continue
      const lessons = new Map<string, LessonHead & { file: string }>()
      const exams = new Map<string, string>()
      const mdir = path.join(cdir, "modules")
      for (const m of fs.existsSync(mdir) ? fs.readdirSync(mdir, { withFileTypes: true }) : []) {
        if (!m.isDirectory()) continue
        for (const f of fs.readdirSync(path.join(mdir, m.name))) {
          const full = path.join(mdir, m.name, f)
          if (f === "exam.yaml") exams.set(m.name, full)
          else if (f.endsWith(".md")) lessons.set(`${m.name}/${f.slice(0, -3)}`, { ...lessonHead(fs.readFileSync(full, "utf8"), path.relative(root, full)), file: full })
        }
      }
      list.push({ id: c.name, file, lessons, exams })
    }
    return list
  }

  function outline(c: Found) {
    const course = compileCourse(fs.readFileSync(c.file, "utf8"), path.relative(root, c.file), c.lessons, new Set(c.exams.keys()), profiles)
    if (course.id !== c.id) throw new Error(`${path.relative(root, c.file)}: id "${course.id}" must match its folder "${c.id}"`)
    outlines.set(c.id, course)
    return course
  }

  /** the outline of the course a content file belongs to */
  function outlineOf(file: string) {
    const course = path.relative(dir, file).split(path.sep)[0]
    return outlines.get(course) ?? scan().filter((c) => c.id === course).map(outline)[0]
  }

  return {
    name: "switchyard-courses",
    enforce: "pre",
    configResolved(cfg) {
      // content paths in errors are relative to the repo root
      root = path.resolve(cfg.root, "../..")
      dir = path.resolve(root, opts.dir ?? "courses")
      profiles = readProfiles(root)
    },
    resolveId(id) {
      if (id === VIRTUAL) return RESOLVED
      if (id === VIRTUAL_RES) return RESOLVED_RES
    },
    load(id) {
      if (id === RESOLVED_RES) {
        const index: Record<string, unknown> = {}
        for (const c of scan()) {
          this.addWatchFile(c.file)
          const lessons = [...c.lessons].map(([key, info]) => {
            this.addWatchFile(info.file)
            const [module, lesson] = key.split("/")
            return { module, lesson, ...lessonLinks(fs.readFileSync(info.file, "utf8"), path.relative(root, info.file)) }
          })
          index[c.id] = { course: c.id, general: courseResources(fs.readFileSync(c.file, "utf8"), path.relative(root, c.file)), lessons }
        }
        return `export const index = ${JSON.stringify(index)}`
      }
      if (id !== RESOLVED) return
      const found = scan()
      const list: Course[] = []
      const lessonLoaders: string[] = []
      const examLoaders: string[] = []
      for (const c of found) {
        this.addWatchFile(c.file)
        list.push(outline(c))
        for (const [key, info] of c.lessons) {
          this.addWatchFile(info.file)
          lessonLoaders.push(`${JSON.stringify(`${c.id}/${key}`)}: () => import(${JSON.stringify(info.file)})`)
        }
        for (const [mid, file] of c.exams) {
          this.addWatchFile(file)
          examLoaders.push(`${JSON.stringify(`${c.id}/${mid}`)}: () => import(${JSON.stringify(file)})`)
        }
      }
      return [
        `export const courses = ${JSON.stringify(list)}`,
        `const lessons = {${lessonLoaders.join(",\n")}}`,
        `const exams = {${examLoaders.join(",\n")}}`,
        `export const loadLesson = (key) => (lessons[key] ? lessons[key]().then((m) => m.default) : Promise.resolve(null))`,
        `export const loadExam = (key) => (exams[key] ? exams[key]().then((m) => m.default) : Promise.resolve(null))`,
        `export const loadResources = (course) => import(${JSON.stringify(VIRTUAL_RES)}).then((m) => m.index[course] ?? null)`,
      ].join("\n")
    },
    transform(code, id) {
      const file = id.split("?")[0]
      if (!isContent(file)) return
      const rel = path.relative(root, file)
      if (file.endsWith(".md") || path.basename(file) === "exam.yaml") {
        const seen: string[] = []
        code = expandIncludes(code, rel, (p) => fs.readFileSync(path.resolve(root, p), "utf8"), seen)
        for (const s of seen) this.addWatchFile(path.resolve(root, s))
      }
      // courses/<course>/modules/<module>/<file>
      const [, , mid] = path.relative(dir, file).split(path.sep)
      const mod = outlineOf(file)?.modules.find((m) => m.id === mid)
      if (file.endsWith(".md")) {
        const expected = path.basename(file, ".md")
        const ref = mod?.lessons.find((l) => l.id === expected)
        const lesson = compileLesson(code, rel, { diagrams: DIAGRAM_NAMES, sandbox: ref ? ref.sandbox : undefined })
        if (lesson.id !== expected) this.error(`${rel}: frontmatter id "${lesson.id}" must match the file name "${expected}"`)
        return { code: `export default ${JSON.stringify(lesson)}`, map: null }
      }
      if (path.basename(file) === "exam.yaml") return { code: `export default ${JSON.stringify(compileExam(code, rel, { sandbox: mod ? mod.sandbox : undefined }))}`, map: null }
    },
    handleHotUpdate(ctx) {
      if (!isContent(ctx.file)) return
      outlines.clear()
      for (const id of [RESOLVED, RESOLVED_RES]) {
        const mod = ctx.server.moduleGraph.getModuleById(id)
        if (mod) ctx.server.moduleGraph.invalidateModule(mod)
      }
      ctx.server.ws.send({ type: "full-reload" })
      return []
    },
  }
}
