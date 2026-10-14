import { ContentError } from "./errors"

const INCLUDE = /^([ \t]*)@include[ \t]+(\S+)[ \t]*$/

/**
 * Expands `@include path` lines, so several tasks can share one setup script (a capstone
 * checkpoint, say). The directive must be alone on its line; the included text gets the
 * directive's indentation, so it works inside YAML block scalars. Paths are relative to
 * the including file and must stay inside its folder. `read` returns a file's text and
 * `seen` collects every included path (for watch lists).
 */
export function expandIncludes(src: string, file: string, read: (path: string) => string, seen: string[] = [], depth = 0): string {
  if (!src.includes("@include")) return src
  const dir = file.includes("/") ? file.slice(0, file.lastIndexOf("/") + 1) : ""
  return src
    .split("\n")
    .map((line, i) => {
      const m = INCLUDE.exec(line)
      if (!m) return line
      const [, indent, rel] = m
      if (rel.startsWith("/") || rel.split("/").includes(".."))
        throw new ContentError(file, i + 1, `@include "${rel}" must be a relative path inside the lesson's folder`)
      if (depth > 4) throw new ContentError(file, i + 1, `@include "${rel}" is nested too deeply`)
      const target = dir + rel
      let text: string
      try {
        text = read(target)
      } catch {
        throw new ContentError(file, i + 1, `@include "${rel}": file not found`)
      }
      seen.push(target)
      text = expandIncludes(text.replace(/\n$/, ""), target, read, seen, depth + 1)
      return text
        .split("\n")
        .map((l) => (l ? indent + l : l))
        .join("\n")
    })
    .join("\n")
}
