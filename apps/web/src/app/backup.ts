/**
 * One backup file for everything the browser keeps: course progress and the personal study layer
 * (notes, bookmarks, highlights). Export writes both into a single bundle so the study work travels
 * with the progress it belongs to; import takes that bundle apart and hands each half back to its
 * store. A file written before the study layer existed is a bare progress state, so a file with no
 * `progress`/`study` envelope is treated as progress alone and still restores.
 *
 * Import is all-or-nothing: `splitBackup` parses and version-checks every present half and throws
 * before anyone commits, so a bundle whose study half is unreadable can never overwrite progress and
 * then report failure.
 */

import { progress } from "@/progress/store"
import { study } from "@/study/store"

export interface BackupParts {
  progress: string | null
  study: string | null
}

/** bundle the two stores' exported JSON into one file */
export function makeBackup(progressJson: string, studyJson: string): string {
  return JSON.stringify({ kind: "switchyard-backup", v: 1, progress: JSON.parse(progressJson), study: JSON.parse(studyJson) }, null, 2)
}

/**
 * Split a backup file into each store's raw JSON, validating every present half up front. A legacy
 * progress-only file (no envelope) comes back as progress alone. Throws on anything this build cannot
 * restore -- malformed JSON, or a half from a different store version -- before any caller commits,
 * which is what keeps {@link importBackup} atomic.
 */
export function splitBackup(json: string): BackupParts {
  let data: unknown
  try {
    data = JSON.parse(json)
  } catch {
    throw new Error("Not a Switchyard backup file.")
  }
  const envelope = typeof data === "object" && data !== null && !Array.isArray(data) && ("progress" in data || "study" in data)
  const bag = data as Record<string, unknown>
  const parts: BackupParts = envelope
    ? { progress: bag.progress != null ? JSON.stringify(bag.progress) : null, study: bag.study != null ? JSON.stringify(bag.study) : null }
    : { progress: json, study: null }
  for (const half of [parts.progress, parts.study]) {
    if (half != null && (JSON.parse(half) as { v?: unknown }).v !== 1) throw new Error("Not a Switchyard backup file.")
  }
  return parts
}

/** Restore a backup atomically: both halves are validated by {@link splitBackup} before either store commits. */
export function importBackup(json: string): void {
  const parts = splitBackup(json)
  if (!parts.progress && !parts.study) throw new Error("Not a Switchyard backup file.")
  if (parts.progress) progress.import(parts.progress)
  if (parts.study) study.import(parts.study)
}
