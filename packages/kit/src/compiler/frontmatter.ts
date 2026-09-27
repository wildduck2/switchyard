import { ContentError } from "./errors"
import { type Obj, yamlAt } from "./yaml"

/** split "---\nyaml\n---\nbody" */
export function frontmatter(src: string, file: string): { meta: Obj; body: string; bodyLine: number } {
  const m = /^---\r?\n([\s\S]*?)\r?\n---\r?\n?/.exec(src)
  if (!m) throw new ContentError(file, 1, "missing YAML frontmatter (--- … ---)")
  return { meta: yamlAt(m[1], file, 2), body: src.slice(m[0].length), bodyLine: m[0].split("\n").length }
}
