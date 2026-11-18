/**
 * Content model for the study engine. Courses are written as YAML and Markdown under
 * courses/ and compiled to these shapes at build time (see compiler/).
 */
import type { SandboxReq } from "./protocol"

/** what a course, module or lesson asks for: "none", or fields that override the level above */
export type SandboxSpec = "none" | { profile?: string; nodes?: number; memory?: number; addons?: string[]; shell?: string }

export interface Source {
  title: string
  url: string
}

export const RESOURCE_KINDS = ["docs", "reference", "guide", "article", "video", "lab", "spec", "tool", "book"] as const
export type ResourceKind = (typeof RESOURCE_KINDS)[number]

/** a link to go further: shown at the end of a lesson and in the Resources library */
export interface Resource extends Source {
  kind: ResourceKind
  /** one line on why it is worth opening */
  note?: string
}

/** every link of one course, for the Resources page; built at build time, loaded lazily */
export interface ResourceIndex {
  course: string
  /** course-wide picks from course.yaml */
  general: Resource[]
  lessons: { module: string; lesson: string; sources: Source[]; resources: Resource[] }[]
}

/* ---------- gradable items ---------- */

export interface ChoiceOption {
  text: string
  correct: boolean
  /** shown after answering, next to this option */
  why?: string
}

/** single or multiple choice question */
export interface QuizItem {
  kind: "quiz"
  id: string
  question: string
  options: ChoiceOption[]
  /** true when more than one option is correct */
  multiple: boolean
  explain?: string
  /** shuffle options when shown (default true) */
  shuffle: boolean
}

/** "type the command" question, graded by exact match (after normalizing) or regex */
export interface CommandItem {
  kind: "command"
  id: string
  question: string
  accept: string[]
  pattern?: string
  placeholder?: string
  explain?: string
}

export interface Check {
  name: string
  /** shell command run inside the sandbox with sh -c */
  run: string
  /** stdout (trimmed) must equal this */
  expect?: string
  /** stdout (trimmed) must fully match this regex (multiline allowed) */
  match?: string
  /** expected exit code (default 0 unless expect/match is given, then any) */
  exit?: number
  /** seconds to wait before running */
  wait?: number
  /** run again every 2 s while it fails, for up to this many seconds: for states that settle, like tasks moving */
  within?: number
  /** seconds one run of the check may take before it fails as timed out (default 30, at most 300) */
  timeout?: number
  /** the node the check runs on (default: the item's node) */
  node?: number
}

/** hands-on task done in the sandbox terminal, graded by checks */
export interface TaskItem {
  kind: "task"
  id: string
  title: string
  goal: string
  hints: string[]
  checks: Check[]
  solution?: string
  /** commands run in the sandbox when the learner asks to set up the task */
  setup?: string
  /** the project folder the task works in, opened by the Editor tab: an absolute path in the sandbox */
  folder?: string
  /** the node whose terminal the task is done in (default 1) */
  node?: number
  /** not needed to complete the lesson */
  optional?: boolean
}

/** write a file (script, Dockerfile, compose file…) that is copied into the sandbox and graded */
export interface ExerciseItem {
  kind: "exercise"
  id: string
  title: string
  prompt: string
  /** absolute path in the sandbox the file is written to */
  file: string
  lang: string
  starter: string
  /** checks on the text itself, run in the browser */
  lint: { name: string; match?: string; not?: string }[]
  /** run in the sandbox right before the checks, for example to create containers the file acts on */
  before?: string
  checks: Check[]
  /** shown one at a time, as a task's are */
  hints: string[]
  solution?: string
  setup?: string
  /** the node the file is written to (default 1) */
  node?: number
  /** not needed to complete the lesson */
  optional?: boolean
}

export interface ChecklistEntry {
  id: string
  /** Markdown */
  text: string
}

/** steps the learner ticks off by hand, for work that happens outside the sandbox */
export interface ChecklistItem {
  kind: "checklist"
  id: string
  title: string
  intro?: string
  items: ChecklistEntry[]
}

export type Gradable = QuizItem | CommandItem | TaskItem | ExerciseItem | ChecklistItem

/* ---------- lesson blocks ---------- */

/** Prebuilt figure images. Paths are course-relative until the web build imports them. */
export interface FigureAsset {
  width: number
  height: number
  alt: string
  light: string
  dark: string
}

export type Block =
  | { kind: "markdown"; md: string }
  | { kind: "callout"; tone: "note" | "tip" | "warning" | "mistakes"; title?: string; md: string }
  | { kind: "diagram"; name: string; caption?: string }
  | { kind: "figure"; name: string; caption?: string; figure: FigureAsset }
  | Gradable

export interface LessonMeta {
  id: string
  title: string
  summary: string
  minutes: number
  objectives: string[]
  /** the documentation the lesson is built on */
  sources: Source[]
  /** further reading, videos, labs and tools */
  resources: Resource[]
}

export interface Lesson extends LessonMeta {
  blocks: Block[]
  /**
   * Code fences coloured at build time, keyed by the fence's language and text.
   *
   * Added by the web app's Vite plugin rather than by the compiler: it needs the native
   * highlighter, and `switchyard check` must stay able to validate content without it.
   * Absent when content is compiled by anything else, which renders code as plain text.
   */
  highlights?: Record<string, string>
}

/* ---------- exams ---------- */

export interface Exam {
  /** as `Lesson.highlights` */
  highlights?: Record<string, string>
  id: string
  title: string
  intro: string
  /** percent needed to pass each part */
  passPercent: number
  /** time limit for the theory part */
  minutes: number
  /** questions drawn per attempt (all when 0 or more than the pool) */
  draw: number
  questions: (QuizItem | CommandItem)[]
  practical: {
    intro: string
    /** run before the practical part starts */
    setup?: string
    tasks: TaskItem[]
    /** for modules without a sandbox, or work the sandbox cannot check */
    checklist?: ChecklistItem
  }
}

/* ---------- course outline ---------- */

export interface LessonRef {
  id: string
  title: string
  objective: string
  /** true when the lesson file exists */
  ready: boolean
  minutes?: number
  /** old ids ("<lesson>" or "<module>/<lesson>") that still lead here */
  aliases: string[]
  /** the effective requirement: lesson over module over course */
  sandbox: SandboxReq | null
}

export interface Module {
  id: string
  title: string
  outcome: string
  /** heading the sidebar groups modules under */
  part?: string
  /** old module ids that still lead here */
  aliases: string[]
  sandbox: SandboxReq | null
  lessons: LessonRef[]
  hasExam: boolean
}

/** the logos the site can draw for a course; a new course adds its own here and in the web app's CourseIcon */
export type CourseIcon =
  | "c"
  | "code"
  | "docker"
  | "git"
  | "kafka"
  | "kubernetes"
  | "linux"
  | "nginx"
  | "postgresql"
  | "redis"
  | "rust"
  | "system-design"
  | "typescript"

export interface Course {
  id: string
  title: string
  /** the logo beside the course's title, wherever the site lists it */
  icon: CourseIcon
  /** draft courses are left out of production builds */
  status: "draft" | "published"
  /** catalog position, lowest first */
  order: number
  tagline: string
  description: string
  level: string
  /** two or three words each, the topics the catalog card shows under a course's thumbnail */
  tags: string[]
  sandbox: SandboxReq | null
  modules: Module[]
}
