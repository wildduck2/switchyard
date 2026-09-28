/**
 * Learner progress, kept in localStorage. One store for lessons, items and exams,
 * read from React with useProgress(selector).
 */
import { useRef, useSyncExternalStore } from "react"

import { type AliasMap, migrateProgress } from "@switchyard/kit/aliases"

export interface ItemState {
  ok: boolean
  tries: number
  /** last answer (option indexes, typed command, file contents) */
  answer?: unknown
  /** the learner looked at the solution before passing */
  assisted?: boolean
  /** skipped (sandbox tasks only) */
  skipped?: boolean
  /** checked off by the learner (checklists): `ok` follows the current answer */
  self?: boolean
  at: number
  /** answered right on the Review page; later than `at` means nothing new was missed since */
  reviewed?: number
}

export interface LessonState {
  started: number
  completed?: number
  items: Record<string, ItemState>
}

export interface ExamAttempt {
  id: string
  started: number
  deadline: number
  finished?: number
  /** question ids in the order shown */
  questions: string[]
  /** per question: option order (quiz) */
  orders: Record<string, number[]>
  answers: Record<string, number[] | string>
  correct?: number
  score?: number
  passed?: boolean
}

export interface ExamState {
  attempts: ExamAttempt[]
  practical: Record<string, ItemState>
  practicalPassedAt?: number
  /** question id: when it was answered right on the Review page */
  reviewed?: Record<string, number>
}

export interface State {
  v: 1
  lessons: Record<string, LessonState>
  exams: Record<string, ExamState>
  /** last visited lesson key */
  last?: string
}

const KEY = "switchyard.learn.v1"
const empty = (): State => ({ v: 1, lessons: {}, exams: {} })

/** parse saved progress and move entries kept under old module and lesson ids */
export function loadState(raw: string | null, map: AliasMap): State {
  if (!raw) return empty()
  try {
    const s = JSON.parse(raw) as State
    return s?.v === 1 ? migrateProgress({ ...empty(), ...s }, map) : empty()
  } catch {
    return empty()
  }
}

const readRaw = () => {
  try {
    return localStorage.getItem(KEY)
  } catch {
    return null
  }
}

let state: State = empty()
let aliases: AliasMap = { modules: new Map(), lessons: new Map() }
const listeners = new Set<() => void>()

/** load saved progress; main.tsx calls this once, before the first render */
export function initProgress(map: AliasMap) {
  aliases = map
  const raw = readRaw()
  state = loadState(raw, map)
  // save migrated keys right away, so the next load has nothing to move
  if (raw && JSON.stringify(state) !== raw) commit(state)
}

function commit(next: State) {
  state = next
  try {
    localStorage.setItem(KEY, JSON.stringify(state))
  } catch {
    /* storage full or blocked: progress lives for this session only */
  }
  for (const l of listeners) l()
}

if (typeof window !== "undefined") {
  window.addEventListener("storage", (e) => {
    if (e.key === KEY) {
      state = loadState(e.newValue, aliases)
      for (const l of listeners) l()
    }
  })
}

function shallowEqual(a: unknown, b: unknown) {
  if (Object.is(a, b)) return true
  if (!a || !b || typeof a !== "object" || typeof b !== "object") return false
  const ka = Object.keys(a)
  const kb = Object.keys(b)
  return ka.length === kb.length && ka.every((k) => Object.is((a as Record<string, unknown>)[k], (b as Record<string, unknown>)[k]))
}

const subscribe = (l: () => void) => {
  listeners.add(l)
  return () => {
    listeners.delete(l)
  }
}

/** read from the store; the selector may build objects, results are compared shallowly */
export function useProgress<T>(select: (s: State) => T): T {
  const cache = useRef<{ state: State; value: T } | null>(null)
  return useSyncExternalStore(subscribe, () => {
    const c = cache.current
    if (c && c.state === state) return c.value
    const value = select(state)
    if (c && shallowEqual(c.value, value)) {
      cache.current = { state, value: c.value }
      return c.value
    }
    cache.current = { state, value }
    return value
  })
}

export type ItemPatch = { ok: boolean; answer?: unknown; assisted?: boolean; skipped?: boolean; self?: boolean }

function nextItem(prev: ItemState | undefined, patch: ItemPatch): ItemState {
  return {
    ok: patch.self ? patch.ok : patch.ok || (prev?.ok ?? false),
    tries: (prev?.tries ?? 0) + (patch.skipped || patch.self ? 0 : 1),
    answer: patch.answer ?? prev?.answer,
    assisted: patch.assisted || prev?.assisted,
    skipped: patch.ok ? false : (patch.skipped ?? prev?.skipped),
    ...(patch.self ? { self: true } : {}),
    at: Date.now(),
  }
}

const lessonOf = (s: State, key: string): LessonState => s.lessons[key] ?? { started: Date.now(), items: {} }

export const progress = {
  get: () => state,

  visit(lessonKey: string) {
    const l = lessonOf(state, lessonKey)
    commit({ ...state, last: lessonKey, lessons: { ...state.lessons, [lessonKey]: l } })
  },

  /** record an attempt on an item; `ok` stays true once earned, except for self-checks */
  record(lessonKey: string, itemId: string, patch: ItemPatch) {
    const l = lessonOf(state, lessonKey)
    commit({ ...state, lessons: { ...state.lessons, [lessonKey]: { ...l, items: { ...l.items, [itemId]: nextItem(l.items[itemId], patch) } } } })
  },

  markAssisted(lessonKey: string, itemId: string) {
    const l = lessonOf(state, lessonKey)
    const prev = l.items[itemId] ?? { ok: false, tries: 0, at: Date.now() }
    commit({ ...state, lessons: { ...state.lessons, [lessonKey]: { ...l, items: { ...l.items, [itemId]: { ...prev, assisted: true } } } } })
  },

  /** complete the lesson when every listed item is passed or skipped */
  settle(lessonKey: string, itemIds: string[]) {
    const l = lessonOf(state, lessonKey)
    if (l.completed) return
    if (itemIds.every((id) => l.items[id]?.ok || l.items[id]?.skipped)) this.complete(lessonKey)
  },

  complete(lessonKey: string) {
    const l = lessonOf(state, lessonKey)
    if (l.completed) return
    commit({ ...state, lessons: { ...state.lessons, [lessonKey]: { ...l, completed: Date.now() } } })
  },

  /** a missed lesson question answered right on the Review page */
  markReviewed(lessonKey: string, itemId: string) {
    const l = state.lessons[lessonKey]
    const prev = l?.items[itemId]
    if (!l || !prev) return
    commit({ ...state, lessons: { ...state.lessons, [lessonKey]: { ...l, items: { ...l.items, [itemId]: { ...prev, reviewed: Date.now() } } } } })
  },

  resetLesson(lessonKey: string) {
    const lessons = { ...state.lessons }
    delete lessons[lessonKey]
    commit({ ...state, lessons })
  },

  /* ---------- exams ---------- */
  exam: (examKey: string): ExamState => state.exams[examKey] ?? { attempts: [], practical: {} },

  saveAttempt(examKey: string, attempt: ExamAttempt) {
    const e = progress.exam(examKey)
    const attempts = e.attempts.some((a) => a.id === attempt.id) ? e.attempts.map((a) => (a.id === attempt.id ? attempt : a)) : [...e.attempts, attempt]
    commit({ ...state, exams: { ...state.exams, [examKey]: { ...e, attempts } } })
  },

  /** record a practical task or the practical checklist; the practical passes once every required id is ok */
  recordPractical(examKey: string, id: string, patch: ItemPatch, requiredIds: string[]) {
    const e = progress.exam(examKey)
    const practical = { ...e.practical, [id]: nextItem(e.practical[id], patch) }
    const done = requiredIds.every((x) => practical[x]?.ok)
    commit({ ...state, exams: { ...state.exams, [examKey]: { ...e, practical, practicalPassedAt: e.practicalPassedAt ?? (done ? Date.now() : undefined) } } })
  },

  /** a missed exam question answered right on the Review page */
  markExamReviewed(examKey: string, questionId: string) {
    const e = progress.exam(examKey)
    commit({ ...state, exams: { ...state.exams, [examKey]: { ...e, reviewed: { ...e.reviewed, [questionId]: Date.now() } } } })
  },

  resetExam(examKey: string) {
    const exams = { ...state.exams }
    delete exams[examKey]
    commit({ ...state, exams })
  },

  /* ---------- whole store ---------- */
  export: () => JSON.stringify(state, null, 2),
  import(json: string) {
    const s = JSON.parse(json) as State
    if (s?.v !== 1) throw new Error("Not a Switchyard progress file")
    commit(migrateProgress({ ...empty(), ...s }, aliases))
  },
  clear: () => commit(empty()),
}

export const bestAttempt = (e: ExamState) =>
  e.attempts.filter((a) => a.finished).reduce<ExamAttempt | null>((b, a) => (!b || (a.score ?? 0) > (b.score ?? 0) ? a : b), null)

export const examPassed = (e: ExamState, hasPractical: boolean) => !!bestAttempt(e)?.passed && (!hasPractical || !!e.practicalPassedAt)
