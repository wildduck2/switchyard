/**
 * One course folder in, compiled content out: the entry point the Vite plugin and
 * `switchyard check` share, so both report the same errors. File access goes through
 * `Fs`, so this stays free of node APIs.
 *
 *   course.yaml                      outline
 *   modules/<module>/<lesson>.md     lesson
 *   modules/<module>/exam.yaml       module exam
 *   diagrams/names.json              diagram names lessons may use
 *   figures/<id>.excalidraw          editable figure scene
 *   figures/<id>.{light,dark}.svg     committed exports (checked, never generated here)
 *
 * In course.yaml, lessons and exams, [[module-id]] becomes "Module N", numbered by the outline.
 */
import {
  compileCourse,
  compileExam,
  compileLesson,
  ContentError,
  courseResources,
  expandIncludes,
  expandModuleRefs,
  type LessonHead,
  lessonHead,
  lessonLinks,
  moduleNumbers,
  type ProfileLimits,
} from "./compiler"
import { parseScene } from "./figures/scene"
import { renderSvg } from "./figures/svg"
import type { Course, Exam, FigureAsset, Lesson, ResourceIndex } from "./types"

/** paths are posix and relative to the course folder */
export interface Fs {
  files(): string[]
  read(rel: string): string
}

export interface BuildEnv {
  /** the course folder's name, which the course id must match */
  folder: string
  /** the folder relative to the repo root, put in front of every path in an error */
  prefix: string
  profiles: ProfileLimits
}

export interface CourseSource {
  course: Course
  diagrams: string[]
  figures: ReadonlySet<string>
  /** "<module>/<lesson>" → file relative to the course folder */
  lessons: Map<string, string>
  /** module id → exam file */
  exams: Map<string, string>
  /** module id → its number, for [[module]] references */
  numbers: ReadonlyMap<string, number>
}

const LESSON = /^modules\/([^/]+)\/([^/]+)\.md$/
const EXAM = /^modules\/([^/]+)\/exam\.yaml$/

function read(fs: Fs, env: BuildEnv, rel: string) {
  try {
    return fs.read(rel)
  } catch {
    throw new ContentError(`${env.prefix}/${rel}`, null, "file not found")
  }
}

/** course.yaml with its [[module]] references expanded, and the module numbers they use */
function outline(fs: Fs, env: BuildEnv) {
  const file = `${env.prefix}/course.yaml`
  const raw = read(fs, env, "course.yaml")
  // the numbers come from the file itself, read with every reference standing in as "Module ?"
  const numbers = moduleNumbers(expandModuleRefs(raw, file, new Map(), true), file)
  return { file, text: expandModuleRefs(raw, file, numbers), numbers }
}

export function readOutline(fs: Fs, env: BuildEnv): CourseSource {
  const lessons = new Map<string, string>()
  const exams = new Map<string, string>()
  const heads = new Map<string, LessonHead>()
  const figures = new Set<string>()
  let diagrams: string[] = []
  const { file, text, numbers } = outline(fs, env)
  for (const rel of fs.files()) {
    if (rel.includes(".sync-conflict-")) continue
    const figure = /^figures\/([a-z0-9]+(?:-[a-z0-9]+)*)\.excalidraw$/.exec(rel)
    if (rel.startsWith("figures/") && rel.endsWith(".excalidraw") && !figure) {
      throw new ContentError(`${env.prefix}/${rel}`, null, "figure filename must be figures/<lowercase-hyphenated-id>.excalidraw")
    }
    if (figure) figures.add(figure[1])
    const l = LESSON.exec(rel)
    const e = EXAM.exec(rel)
    if (l) {
      lessons.set(`${l[1]}/${l[2]}`, rel)
      // an unknown reference is reported when the lesson itself is built
      heads.set(`${l[1]}/${l[2]}`, lessonHead(expandModuleRefs(read(fs, env, rel), `${env.prefix}/${rel}`, numbers, true), `${env.prefix}/${rel}`))
    } else if (e) exams.set(e[1], rel)
    else if (rel === "diagrams/names.json") diagrams = parseNames(read(fs, env, rel), `${env.prefix}/${rel}`)
  }
  const course = compileCourse(text, file, heads, new Set(exams.keys()), env.profiles)
  if (course.id !== env.folder) throw new ContentError(file, null, `id "${course.id}" must match its folder "${env.folder}"`)
  return { course, diagrams, figures, lessons, exams, numbers }
}

/** Validate exact exports, so changes to either the scene or renderer require regeneration. */
function buildFigure(name: string, fs: Fs, env: BuildEnv, seen: string[] = []): FigureAsset {
  const rel = `figures/${name}.excalidraw`
  const file = `${env.prefix}/${rel}`
  const scene = parseScene(read(fs, env, rel), file)
  const { id, width, height, alt } = scene.customData.switchyard
  if (id !== name) throw new ContentError(file, null, `figure id "${id}" must match the file name "${name}"`)
  const light = `figures/${name}.light.svg`
  const dark = `figures/${name}.dark.svg`
  for (const theme of ["light", "dark"] as const) {
    const svg = theme === "light" ? light : dark
    if (read(fs, env, svg) !== renderSvg(scene, theme)) {
      throw new ContentError(`${env.prefix}/${svg}`, null, "figure export is out of date; run bun run figures:generate")
    }
  }
  seen.push(rel, light, dark)
  return { width, height, alt, light, dark }
}

function parseNames(text: string, file: string): string[] {
  let names: unknown
  try {
    names = JSON.parse(text)
  } catch {
    throw new ContentError(file, null, "is not valid JSON")
  }
  if (!Array.isArray(names) || !names.every((n) => typeof n === "string")) throw new ContentError(file, null, "must be a JSON array of diagram names")
  return names
}

/**
 * The module a LESSON belongs to, used to reject a reference to that same module.
 *
 * Only lessons: every exam.yaml titles itself "[[its-own-module]] exam: …", which renders as
 * "Module 28 exam: Windows containers" and is a label rather than a cross-reference.
 */
const moduleOf = (rel: string) => (rel.endsWith(".md") ? /^modules\/([^/]+)\//.exec(rel)?.[1] : undefined)

/** the file's text with [[module]] references expanded */
function withRefs(numbers: ReadonlyMap<string, number>, fs: Fs, env: BuildEnv, rel: string) {
  return expandModuleRefs(read(fs, env, rel), `${env.prefix}/${rel}`, numbers, false, moduleOf(rel))
}

/** the file's text with [[module]] references and @include lines expanded; `seen` gets the included files, relative to the course folder */
function source(src: CourseSource, fs: Fs, env: BuildEnv, rel: string, seen: string[]) {
  const found: string[] = []
  const strip = (p: string) => p.slice(env.prefix.length + 1)
  const text = expandIncludes(withRefs(src.numbers, fs, env, rel), `${env.prefix}/${rel}`, (p) => fs.read(strip(p)), found)
  seen.push(...found.map(strip))
  return text
}

export function buildLesson(src: CourseSource, key: string, fs: Fs, env: BuildEnv, seen: string[] = []): Lesson {
  const rel = src.lessons.get(key)
  if (!rel) throw new ContentError(`${env.prefix}/modules/${key}.md`, null, "file not found")
  const file = `${env.prefix}/${rel}`
  const [mid, lid] = key.split("/")
  const ref = src.course.modules.find((m) => m.id === mid)?.lessons.find((l) => l.id === lid)
  if (!ref) throw new ContentError(file, null, `lesson "${key}" is not listed in course.yaml`)
  const text = source(src, fs, env, rel, seen)
  const lesson = compileLesson(text, file, {
    diagrams: src.diagrams,
    sandbox: ref.sandbox,
    resolveFigure: (name) => (src.figures.has(name) ? buildFigure(name, fs, env, seen) : undefined),
  })
  if (lesson.id !== lid) {
    const line = text.split("\n").findIndex((l) => /^id\s*:/.test(l)) + 1
    throw new ContentError(file, line || null, `frontmatter id "${lesson.id}" must match the file name "${lid}"`)
  }
  return lesson
}

export function buildExam(src: CourseSource, moduleId: string, fs: Fs, env: BuildEnv, seen: string[] = []): Exam {
  const rel = src.exams.get(moduleId)
  if (!rel) throw new ContentError(`${env.prefix}/modules/${moduleId}/exam.yaml`, null, "file not found")
  const file = `${env.prefix}/${rel}`
  const mod = src.course.modules.find((m) => m.id === moduleId)
  if (!mod) throw new ContentError(file, null, `module "${moduleId}" is not listed in course.yaml`)
  return compileExam(source(src, fs, env, rel, seen), file, { sandbox: mod.sandbox })
}

/** every source and resource of the course, lessons in outline order */
export function buildResources(src: CourseSource, fs: Fs, env: BuildEnv): ResourceIndex {
  const lessons: ResourceIndex["lessons"] = []
  for (const m of src.course.modules) {
    for (const l of m.lessons) {
      const rel = src.lessons.get(`${m.id}/${l.id}`)
      if (rel) lessons.push({ module: m.id, lesson: l.id, ...lessonLinks(withRefs(src.numbers, fs, env, rel), `${env.prefix}/${rel}`) })
    }
  }
  const { file, text } = outline(fs, env)
  return { course: src.course.id, general: courseResources(text, file), lessons }
}

/** compile everything; one error per file at most */
export function checkCourse(fs: Fs, env: BuildEnv): { course: Course | null; errors: string[] } {
  const message = (e: unknown, rel: string) => (e instanceof ContentError ? e.message : `${env.prefix}/${rel}: ${(e as Error).message}`)
  let src: CourseSource
  try {
    src = readOutline(fs, env)
  } catch (e) {
    return { course: null, errors: [message(e, "course.yaml")] }
  }
  const errors: string[] = []
  // Include unused scenes: an unfinished edit must not silently leave stale committed assets.
  for (const name of src.figures) {
    try {
      buildFigure(name, fs, env)
    } catch (e) {
      errors.push(message(e, `figures/${name}.excalidraw`))
    }
  }
  for (const [key, rel] of src.lessons) {
    try {
      buildLesson(src, key, fs, env)
    } catch (e) {
      errors.push(message(e, rel))
    }
  }
  for (const [mid, rel] of src.exams) {
    try {
      buildExam(src, mid, fs, env)
    } catch (e) {
      errors.push(message(e, rel))
    }
  }
  // lesson links are checked with each lesson; course.yaml's own resources are left
  try {
    const { file, text } = outline(fs, env)
    courseResources(text, file)
  } catch (e) {
    errors.push(message(e, "course.yaml"))
  }
  return { course: src.course, errors: [...new Set(errors)].sort() }
}
