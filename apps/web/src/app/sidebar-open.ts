/** The modules and parts a course's sidebar has open, kept in this browser so a reload opens the same */
import { browserStore, isRecord, readJson, type Store, writeJson } from "@/lib/stored"

export interface OpenTree {
  modules: string[]
  parts: string[]
}

const key = (course: string) => `switchyard.sidebar.${course}`
const strings = (v: unknown): v is string[] => Array.isArray(v) && v.every((x) => typeof x === "string")

export function savedTree(course: string, store: Store = browserStore): OpenTree | null {
  const v = readJson(key(course), store)
  return isRecord(v) && strings(v.modules) && strings(v.parts) ? { modules: v.modules, parts: v.parts } : null
}

export function saveTree(course: string, tree: OpenTree, store: Store = browserStore): void {
  writeJson(key(course), tree, store)
}

/**
 * What the tree opens with: what it had open last time, with the module on screen and its part
 * added; the first time, the module on screen, else the first, and `part`, the one holding it
 */
export function treeToOpen(saved: OpenTree | null, current: string | null, first: string | undefined, part: string | null) {
  if (!saved) {
    const m = current ?? first
    return { modules: new Set(m ? [m] : []), parts: new Set(part ? [part] : []) }
  }
  return {
    modules: new Set(current ? [...saved.modules, current] : saved.modules),
    parts: new Set(current && part ? [...saved.parts, part] : saved.parts),
  }
}
