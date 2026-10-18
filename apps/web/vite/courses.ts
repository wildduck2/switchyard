/**
 * Vite plugin for course content: every `courses/<id>/` folder with a course.yaml.
 *
 * `import { courses, profiles, loadLesson, loadExam, loadResources, loadDiagrams } from "virtual:courses"`
 * gives the outlines, the sandbox profiles and lazy loaders. Each lesson and exam is
 * compiled at build time into its own chunk, through the same entry as `switchyard check`,
 * so content errors fail the build with the file and line. Draft courses only show in dev.
 */
import fs from "node:fs"
import path from "node:path"
import type { Plugin, ViteDevServer } from "vite"

import { type BuildEnv, buildExam, buildLesson, buildResources, type CourseSource, checkCourse, type Fs, readOutline } from "@switchyard/kit/build"
import { dirFs, findRoot, readProfiles } from "@switchyard/kit/fs"
import type { Exam, Lesson } from "@switchyard/kit/types"

import { highlightsOf } from "./highlight.ts"
import { hasLegacyDiagrams, lessonModule } from "./figures.ts"

const VIRTUAL = "virtual:courses"
const RESOURCES = "virtual:course-resources/"

interface Entry {
  dir: string
  fs: Fs
  env: BuildEnv
  src: CourseSource
}

export function courses(): Plugin {
  let root = process.cwd()
  let serve = false
  let cache: Map<string, Entry> | null = null
  /** highlighted fences, keyed across the whole build: identical snippets recur between lessons */
  const highlighted = new Map<string, string>()
  const coursesDir = () => path.join(root, "courses")
  const inside = (file: string, ...dirs: string[]) => dirs.some((d) => file.startsWith(path.join(root, d) + path.sep))

  /** every course folder, compiled lazily and kept until content changes */
  function all() {
    if (cache) return cache
    const profiles = readProfiles(root)
    const found = new Map<string, Entry>()
    for (const d of fs.existsSync(coursesDir()) ? fs.readdirSync(coursesDir(), { withFileTypes: true }) : []) {
      const dir = path.join(coursesDir(), d.name)
      if (!d.isDirectory() || !fs.existsSync(path.join(dir, "course.yaml"))) continue
      const cfs = dirFs(dir)
      const env = { folder: d.name, prefix: `courses/${d.name}`, profiles }
      found.set(d.name, { dir, fs: cfs, env, src: readOutline(cfs, env) })
    }
    cache = found
    return found
  }
  const shipped = () =>
    [...all().values()]
      .filter((e) => serve || e.src.course.status === "published")
      .sort((a, b) => a.src.course.order - b.src.course.order || a.src.course.title.localeCompare(b.src.course.title))

  function virtualCourses() {
    const list = shipped()
    const lessons: string[] = []
    const exams: string[] = []
    const resources: string[] = []
    const diagrams: string[] = []
    for (const { dir, src, fs: courseFs, env } of list) {
      const id = src.course.id
      for (const m of src.course.modules) {
        for (const l of m.lessons) {
          const rel = src.lessons.get(`${m.id}/${l.id}`)
          if (rel) lessons.push(`${JSON.stringify(`${id}/${m.id}/${l.id}`)}: () => import(${JSON.stringify(path.join(dir, rel))})`)
        }
        const exam = src.exams.get(m.id)
        if (exam) exams.push(`${JSON.stringify(`${id}/${m.id}`)}: () => import(${JSON.stringify(path.join(dir, exam))})`)
      }
      resources.push(`${JSON.stringify(id)}: () => import(${JSON.stringify(RESOURCES + id)})`)
      const registry = path.join(dir, "diagrams/registry.tsx")
      // Converted courses ship images only. Retain the registry loader for legacy lessons.
      if (fs.existsSync(registry) && hasLegacyDiagrams(src, courseFs, env)) diagrams.push(`${JSON.stringify(id)}: () => import(${JSON.stringify(registry)})`)
    }
    const profiles = [...readProfiles(root).values()].map(({ name, title, description, nodes, addons }) => ({
      name,
      title,
      description,
      maxNodes: nodes.max,
      addons: addons.map((a) => ({ name: a.name, title: a.title })),
    }))
    return [
      `export const courses = ${JSON.stringify(list.map((e) => e.src.course))}`,
      `export const profiles = ${JSON.stringify(profiles)}`,
      `const lessons = {${lessons.join(",\n")}}`,
      `const exams = {${exams.join(",\n")}}`,
      `const resources = {${resources.join(",\n")}}`,
      `const diagrams = {${diagrams.join(",\n")}}`,
      `const load = (loaders, key, pick) => (loaders[key] ? loaders[key]().then(pick) : Promise.resolve(null))`,
      `export const loadLesson = (key) => load(lessons, key, (m) => m.default)`,
      `export const loadExam = (key) => load(exams, key, (m) => m.default)`,
      `export const loadResources = (course) => load(resources, course, (m) => m.default)`,
      `export const loadDiagrams = (course) => load(diagrams, course, (m) => m.DIAGRAMS).then((d) => d ?? {})`,
    ].join("\n")
  }

  function reload(server: ViteDevServer) {
    cache = null
    for (const mod of server.moduleGraph.idToModuleMap.values()) {
      if (mod.id?.startsWith(`\0${VIRTUAL}`)) server.moduleGraph.invalidateModule(mod)
    }
    server.ws.send({ type: "full-reload" })
  }

  return {
    name: "switchyard-courses",
    enforce: "pre",
    configResolved(cfg) {
      root = findRoot(cfg.root)
      serve = cfg.command === "serve"
    },
    configureServer(server) {
      // content lives outside apps/web; new and deleted files change the outline too
      server.watcher.add([coursesDir(), path.join(root, "sandboxes")])
      const onFile = (file: string) => inside(file, "courses", "sandboxes") && reload(server)
      server.watcher.on("add", onFile)
      server.watcher.on("unlink", onFile)
    },
    buildStart() {
      if (serve) return
      // every file of every shipped course, including ones no outline links to
      const errors = shipped().flatMap((e) => checkCourse(e.fs, e.env).errors)
      if (errors.length) this.error(`content errors:\n${errors.join("\n")}`)
    },
    resolveId(id) {
      if (id === VIRTUAL || id.startsWith(RESOURCES)) return `\0${id}`
    },
    load(id) {
      if (id === `\0${VIRTUAL}`) return virtualCourses()
      if (id.startsWith(`\0${RESOURCES}`)) {
        const e = all().get(id.slice(RESOURCES.length + 1))
        return e ? `export default ${JSON.stringify(buildResources(e.src, e.fs, e.env))}` : "export default null"
      }
    },
    transform(_code, id) {
      const file = id.split("?")[0]
      if (!inside(file, "courses")) return
      // courses/<course>/modules/<module>/<lesson>.md or …/exam.yaml
      const [course, modules, mid, name, ...rest] = path.relative(coursesDir(), file).split(path.sep)
      if (modules !== "modules" || !name || rest.length) return
      const e = all().get(course)
      if (!e) return
      const seen: string[] = []
      let data: Lesson | Exam
      if (name === "exam.yaml") data = buildExam(e.src, mid, e.fs, e.env, seen)
      else if (name.endsWith(".md")) data = buildLesson(e.src, `${mid}/${name.slice(0, -3)}`, e.fs, e.env, seen)
      else return
      for (const s of seen) this.addWatchFile(path.join(e.dir, s))
      // code fences, coloured here rather than in the browser
      const withCode = { ...data, highlights: highlightsOf(data, highlighted) }
      return { code: lessonModule(withCode, e.dir), map: null }
    },
    handleHotUpdate(ctx) {
      if (!inside(ctx.file, "courses", "sandboxes")) return
      // diagrams are components: let React refresh them
      if (/\.[jt]sx?$/.test(ctx.file)) return
      reload(ctx.server)
      return []
    },
  }
}
