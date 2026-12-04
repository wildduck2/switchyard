/**
 * Personal study data kept in the browser: notes now, bookmarks and highlights in later slices.
 * One module-level store, read from React with useStudy(selector). Mirrors progress/store.ts:
 * same useSyncExternalStore + shallowEqual cache, same cross-tab storage listener, same
 * "load, migrate renamed ids, persist if it changed" boot.
 */
import { useRef, useSyncExternalStore } from "react"

import { shallowEqual } from "@/lib/shallow"

import { type AliasMap, resolveLesson } from "@switchyard/kit/aliases"

export interface Note {
  json: unknown
  text: string
  updatedAt: number
}

export interface Bookmark {
  id: string
  course: string
  module: string
  lesson: string
  anchorId: string | null
  label: string
  createdAt: number
}

export interface Highlight {
  id: string
  quote: string
  prefix: string
  suffix: string
  color: string
  createdAt: number
}

/** the popup's three surfaces, remembered across visits */
export type StudyTab = "notes" | "highlights" | "bookmarks"

export interface UiState {
  /** distance from the viewport's right and bottom edges to the popup's, so the pill and the card share a corner */
  pos: { right: number; bottom: number } | null
  collapsed: boolean
  lastTab?: StudyTab
}

export interface Study {
  v: 1
  notes: { global: Note | null; byLesson: Record<string, Note> }
  bookmarks: Bookmark[]
  highlights: Record<string, Highlight[]>
  ui: UiState
}

const KEY = "switchyard.study.v1"

// collapsed by default: a quiet pill in the corner, not an editor open over every page
export const emptyStudy = (): Study => ({ v: 1, notes: { global: null, byLesson: {} }, bookmarks: [], highlights: {}, ui: { pos: null, collapsed: true } })

/** entries saved under an old lesson key move to the current one, but only when nothing is saved there yet; null when nothing moved */
function moveNotes(rec: Record<string, Note>, map: AliasMap): Record<string, Note> | null {
  let out: Record<string, Note> | null = null
  for (const [key, value] of Object.entries(rec)) {
    const [c, m, l] = key.split("/")
    const to = c && m && l ? resolveLesson(map, c, m, l) : null
    if (!to) continue
    const target = `${c}/${to.module}/${to.lesson}`
    if (target === key || target in (out ?? rec)) continue
    out ??= { ...rec }
    out[target] = value
    delete out[key]
  }
  return out
}

/** move notes kept under old ids to their current ids; returns the same object when nothing moved */
export function migrateStudy(s: Study, map: AliasMap): Study {
  const byLesson = moveNotes(s.notes.byLesson, map)
  if (!byLesson) return s
  return { ...s, notes: { ...s.notes, byLesson } }
}

/** parse saved study data, filling missing fields and migrating renamed lesson keys; junk or a wrong version loads empty */
export function loadStudy(raw: string | null, map: AliasMap): Study {
  if (!raw) return emptyStudy()
  try {
    const s = JSON.parse(raw) as Partial<Study>
    if (s?.v !== 1) return emptyStudy()
    const base = emptyStudy()
    const savedUi: Partial<UiState> = s.ui ?? {}
    const savedPos = savedUi.pos
    const pos =
      savedPos && typeof savedPos.right === "number" && typeof savedPos.bottom === "number" ? { right: savedPos.right, bottom: savedPos.bottom } : null
    const normalized: Study = {
      v: 1,
      notes: { global: s.notes?.global ?? null, byLesson: s.notes?.byLesson ?? {} },
      bookmarks: Array.isArray(s.bookmarks) ? s.bookmarks : [],
      highlights: s.highlights && typeof s.highlights === "object" ? s.highlights : {},
      ui: { ...base.ui, ...savedUi, pos },
    }
    return migrateStudy(normalized, map)
  } catch {
    return emptyStudy()
  }
}

const readRaw = () => {
  try {
    return localStorage.getItem(KEY)
  } catch {
    return null
  }
}

let state: Study = emptyStudy()
let aliases: AliasMap = { modules: new Map(), lessons: new Map() }
const listeners = new Set<() => void>()

/** load saved study data; main.tsx calls this once, before the first render */
export function initStudy(map: AliasMap) {
  aliases = map
  const raw = readRaw()
  state = loadStudy(raw, map)
  if (raw && JSON.stringify(state) !== raw) commit(state)
}

function commit(next: Study) {
  state = next
  try {
    localStorage.setItem(KEY, JSON.stringify(state))
  } catch {
    /* storage full or blocked: study data lives for this session only */
  }
  for (const l of listeners) l()
}

if (typeof window !== "undefined") {
  window.addEventListener("storage", (e) => {
    if (e.key === KEY) {
      state = loadStudy(e.newValue, aliases)
      for (const l of listeners) l()
    }
  })
}

const subscribe = (l: () => void) => {
  listeners.add(l)
  return () => {
    listeners.delete(l)
  }
}

export function useStudy<T>(select: (s: Study) => T): T {
  const cache = useRef<{ state: Study; select: (s: Study) => T; value: T } | null>(null)
  const snapshot = () => {
    const c = cache.current
    if (c && c.state === state && c.select === select) return c.value
    const value = select(state)
    cache.current = { state, select, value: c && shallowEqual(c.value, value) ? c.value : value }
    return cache.current.value
  }
  return useSyncExternalStore(subscribe, snapshot, snapshot)
}

const now = () => Date.now()

export const study = {
  get: () => state,

  getNote: (lessonKey: string): Note | null => state.notes.byLesson[lessonKey] ?? null,

  setNote(lessonKey: string, json: unknown, text: string) {
    commit({ ...state, notes: { ...state.notes, byLesson: { ...state.notes.byLesson, [lessonKey]: { json, text, updatedAt: now() } } } })
  },

  deleteNote(lessonKey: string) {
    if (!state.notes.byLesson[lessonKey]) return
    const byLesson = { ...state.notes.byLesson }
    delete byLesson[lessonKey]
    commit({ ...state, notes: { ...state.notes, byLesson } })
  },

  setGlobalNote(json: unknown, text: string) {
    commit({ ...state, notes: { ...state.notes, global: { json, text, updatedAt: now() } } })
  },

  setPos(pos: { right: number; bottom: number } | null) {
    commit({ ...state, ui: { ...state.ui, pos } })
  },

  setCollapsed(collapsed: boolean) {
    commit({ ...state, ui: { ...state.ui, collapsed } })
  },

  setTab(tab: StudyTab) {
    commit({ ...state, ui: { ...state.ui, lastTab: tab } })
  },

  clear: () => commit(emptyStudy()),
}
