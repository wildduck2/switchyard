/**
 * One backup file for everything the browser keeps: course progress and the personal study layer
 * (notes, bookmarks, highlights). Export writes both into a single bundle so the study work travels
 * with the progress it belongs to; import takes that bundle apart and hands each half back to its
 * store. A file written before the study layer existed is a bare progress state, so splitBackup
 * treats anything without a `progress`/`study` envelope as progress alone and still restores it.
 */

export interface BackupParts {
  progress: string | null
  study: string | null
}

/** bundle the two stores' exported JSON into one file */
export function makeBackup(progressJson: string, studyJson: string): string {
  return JSON.stringify({ kind: "switchyard-backup", v: 1, progress: JSON.parse(progressJson), study: JSON.parse(studyJson) }, null, 2)
}

/** split a backup file into each store's raw JSON; a legacy progress-only file comes back as progress alone */
export function splitBackup(json: string): BackupParts {
  const data = JSON.parse(json) as Record<string, unknown>
  if (data && typeof data === "object" && !Array.isArray(data) && ("progress" in data || "study" in data)) {
    return {
      progress: data.progress != null ? JSON.stringify(data.progress) : null,
      study: data.study != null ? JSON.stringify(data.study) : null,
    }
  }
  return { progress: json, study: null }
}
