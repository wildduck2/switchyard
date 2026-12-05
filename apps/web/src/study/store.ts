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
  /** an optional comment the reader attaches to the highlight; absent until one is written */
  note?: string
  createdAt: number
}

/** the popup's three surfaces, remembered across visits */
export type StudyTab = "notes" | "highlights" | "bookmarks"

export interface UiState {
  /** distance from the viewport's right and bottom edges to the popup's, so the pill and the card share a corner */
  pos: { right: number; bottom: number } | null
  /** the card's size when the reader has resized it; absent means the default square */
  size?: { w: number; h: number }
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

/** rewrite each bookmark's module/lesson to the current id; returns null when nothing moved (canonical ids resolve to null) */
function moveBookmarks(list: Bookmark[], map: AliasMap): Bookmark[] | null {
  let changed = false
  const out = list.map((b) => {
    const to = resolveLesson(map, b.course, b.module, b.lesson)
    if (!to || (to.module === b.module && to.lesson === b.lesson)) return b
    changed = true
    return { ...b, module: to.module, lesson: to.lesson }
  })
  return changed ? out : null
}

/** highlight lists saved under an old lesson key move to the current one, but only when nothing is saved there yet; null when nothing moved */
function moveHighlights(rec: Record<string, Highlight[]>, map: AliasMap): Record<string, Highlight[]> | null {
  let out: Record<string, Highlight[]> | null = null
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

/** move notes, bookmarks and highlights kept under old ids to their current ids; returns the same object when nothing moved */
export function migrateStudy(s: Study, map: AliasMap): Study {
  const byLesson = moveNotes(s.notes.byLesson, map)
  const bookmarks = moveBookmarks(s.bookmarks, map)
  const highlights = moveHighlights(s.highlights, map)
  if (!byLesson && !bookmarks && !highlights) return s
  return {
    ...s,
    notes: byLesson ? { ...s.notes, byLesson } : s.notes,
    bookmarks: bookmarks ?? s.bookmarks,
    highlights: highlights ?? s.highlights,
  }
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
    const savedSize = savedUi.size
    const size = savedSize && typeof savedSize.w === "number" && typeof savedSize.h === "number" ? { w: savedSize.w, h: savedSize.h } : undefined
    const normalized: Study = {
      v: 1,
      notes: { global: s.notes?.global ?? null, byLesson: s.notes?.byLesson ?? {} },
      bookmarks: Array.isArray(s.bookmarks) ? s.bookmarks : [],
      highlights: s.highlights && typeof s.highlights === "object" ? s.highlights : {},
      ui: { ...base.ui, ...savedUi, pos, size },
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

  setSize(size: { w: number; h: number }) {
    commit({ ...state, ui: { ...state.ui, size } })
  },

  setTab(tab: StudyTab) {
    commit({ ...state, ui: { ...state.ui, lastTab: tab } })
  },

  addBookmark(input: Omit<Bookmark, "id" | "createdAt">): string {
    const id = crypto.randomUUID()
    const bookmark: Bookmark = { id, createdAt: now(), ...input }
    commit({ ...state, bookmarks: [bookmark, ...state.bookmarks] })
    return id
  },

  deleteBookmark(id: string) {
    commit({ ...state, bookmarks: state.bookmarks.filter((b) => b.id !== id) })
  },

  setBookmarkLabel(id: string, label: string) {
    commit({ ...state, bookmarks: state.bookmarks.map((b) => (b.id === id ? { ...b, label } : b)) })
  },

  addHighlight(lessonKey: string, input: Omit<Highlight, "id" | "createdAt">): string {
    const id = crypto.randomUUID()
    const highlight: Highlight = { id, createdAt: now(), ...input }
    const list = state.highlights[lessonKey] ?? []
    commit({ ...state, highlights: { ...state.highlights, [lessonKey]: [highlight, ...list] } })
    return id
  },

  setHighlightColor(lessonKey: string, id: string, color: string) {
    const list = state.highlights[lessonKey]
    if (!list) return
    commit({ ...state, highlights: { ...state.highlights, [lessonKey]: list.map((h) => (h.id === id ? { ...h, color } : h)) } })
  },

  setHighlightNote(lessonKey: string, id: string, note: string) {
    const list = state.highlights[lessonKey]
    if (!list) return
    const trimmed = note.trim()
    const next = list.map((h) => {
      if (h.id !== id) return h
      // an empty comment drops the field rather than storing "", so a noted highlight is simply one with a note
      const { note: _drop, ...rest } = h
      return trimmed ? { ...rest, note: trimmed } : rest
    })
    commit({ ...state, highlights: { ...state.highlights, [lessonKey]: next } })
  },

  deleteHighlight(lessonKey: string, id: string) {
    const list = state.highlights[lessonKey]
    if (!list) return
    const next = list.filter((h) => h.id !== id)
    const highlights = { ...state.highlights }
    if (next.length === 0) delete highlights[lessonKey]
    else highlights[lessonKey] = next
    commit({ ...state, highlights })
  },

  /* ---------- whole store ---------- */
  // ui (popup position, collapsed, last tab) is device-local, so a portable backup leaves it out
  export: () => JSON.stringify({ v: state.v, notes: state.notes, bookmarks: state.bookmarks, highlights: state.highlights }, null, 2),
  import(json: string) {
    const parsed = JSON.parse(json) as { v?: unknown }
    if (parsed?.v !== 1) throw new Error("Not Switchyard study data")
    // keep this browser's current popup ui; importing data should not move or restyle the popup
    commit({ ...loadStudy(json, aliases), ui: state.ui })
  },
  clear: () => commit(emptyStudy()),
}
