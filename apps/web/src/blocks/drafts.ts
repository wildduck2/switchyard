/**
 * What the learner has in each exercise's editor, kept in this browser so a reload, or the page
 * drawn again, finds the code as they left it rather than as they last checked it. One record
 * holds every exercise's, by the lesson's key and the exercise's id.
 */
import { browserStore, isRecord, readJson, type Store, writeJson } from "@/lib/stored"

const KEY = "switchyard.drafts"

const drafts = (store: Store): Record<string, unknown> => {
  const v = readJson(KEY, store)
  return isRecord(v) ? v : {}
}

export function draftOf(exercise: string, store: Store = browserStore): string | null {
  const d = drafts(store)[exercise]
  return typeof d === "string" ? d : null
}

export function saveDraft(exercise: string, code: string, store: Store = browserStore): void {
  writeJson(KEY, { ...drafts(store), [exercise]: code }, store)
}
