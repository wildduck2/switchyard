/**
 * One course folder in, compiled content out: the entry point the Vite plugin and
 * `switchyard check` share, so both report the same errors. File access goes through
 * `Fs`, so this stays free of node APIs.
 *
 *   course.yaml                      outline
 *   modules/<module>/<lesson>.md     lesson
 *   modules/<module>/exam.yaml       module exam
 *   diagrams/names.json              diagram names lessons may use
 */
import {
  compileCourse,
  compileExam,
  compileLesson,
  ContentError,
  courseResources,
  expandIncludes,
  type LessonHead,
  lessonHead,
  lessonLinks,
  type ProfileLimits,
} from "./compiler"
import type { Course, Exam, Lesson, ResourceIndex } from "./types"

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
  /** "<module>/<lesson>" → file relative to the course folder */
  lessons: Map<string, string>
  /** module id → exam file */
  exams: Map<string, string>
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

export function readOutline(fs: Fs, env: BuildEnv): CourseSource {
  const lessons = new Map<string, string>()
  const exams = new Map<string, string>()
  const heads = new Map<string, LessonHead>()
  let diagrams: string[] = []
  for (const rel of fs.files()) {
    const l = LESSON.exec(rel)
    const e = EXAM.exec(rel)
    if (l) {
      lessons.set(`${l[1]}/${l[2]}`, rel)
      heads.set(`${l[1]}/${l[2]}`, lessonHead(read(fs, env, rel), `${env.prefix}/${rel}`))
    } else if (e) exams.set(e[1], rel)
    else if (rel === "diagrams/names.json") diagrams = parseNames(read(fs, env, rel), `${env.prefix}/${rel}`)
  }
  const file = `${env.prefix}/course.yaml`
  const course = compileCourse(read(fs, env, "course.yaml"), file, heads, new Set(exams.keys()), env.profiles)
  if (course.id !== env.folder) throw new ContentError(file, null, `id "${course.id}" must match its folder "${env.folder}"`)
  return { course, diagrams, lessons, exams }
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

/** the file's text with @include lines expanded; `seen` gets the included files, relative to the course folder */
function source(fs: Fs, env: BuildEnv, rel: string, seen: string[]) {
  const found: string[] = []
  const strip = (p: string) => p.slice(env.prefix.length + 1)
  const text = expandIncludes(read(fs, env, rel), `${env.prefix}/${rel}`, (p) => fs.read(strip(p)), found)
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
  const text = source(fs, env, rel, seen)
  const lesson = compileLesson(text, file, { diagrams: src.diagrams, sandbox: ref.sandbox })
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
  return compileExam(source(fs, env, rel, seen), file, { sandbox: mod.sandbox })
}

/** every source and resource of the course, lessons in outline order */
export function buildResources(src: CourseSource, fs: Fs, env: BuildEnv): ResourceIndex {
  const lessons: ResourceIndex["lessons"] = []
  for (const m of src.course.modules) {
    for (const l of m.lessons) {
      const rel = src.lessons.get(`${m.id}/${l.id}`)
      if (rel) lessons.push({ module: m.id, lesson: l.id, ...lessonLinks(read(fs, env, rel), `${env.prefix}/${rel}`) })
    }
  }
  return { course: src.course.id, general: courseResources(read(fs, env, "course.yaml"), `${env.prefix}/course.yaml`), lessons }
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
    courseResources(read(fs, env, "course.yaml"), `${env.prefix}/course.yaml`)
  } catch (e) {
    errors.push(message(e, "course.yaml"))
  }
  return { course: src.course, errors: errors.sort() }
}
