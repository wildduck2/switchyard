/**
 * Content model for the study engine. Courses are written as YAML and Markdown under
 * /content/courses and compiled to these shapes at build time (see compiler.ts).
 */

export interface Source {
  title: string
  url: string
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
  solution?: string
  setup?: string
}

export type Gradable = QuizItem | CommandItem | TaskItem | ExerciseItem

/* ---------- lesson blocks ---------- */

export type Block =
  | { kind: "markdown"; md: string }
  | { kind: "callout"; tone: "note" | "tip" | "warning" | "mistakes"; title?: string; md: string }
  | { kind: "diagram"; name: string; caption?: string }
  | Gradable

export interface LessonMeta {
  id: string
  title: string
  summary: string
  minutes: number
  objectives: string[]
  sources: Source[]
}

export interface Lesson extends LessonMeta {
  blocks: Block[]
}

/* ---------- exams ---------- */

export interface Exam {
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
}

export interface Module {
  id: string
  title: string
  outcome: string
  lessons: LessonRef[]
  hasExam: boolean
}

export interface Course {
  id: string
  title: string
  tagline: string
  description: string
  level: string
  sandbox: { image: string; notes: string }
  modules: Module[]
}
