import { ContentError } from "./errors"

const REF = /\[\[([a-z0-9][a-z0-9-]*)\]\]/g

/**
 * Expands `[[module-id]]` to "Module N", N being the module's place in the outline, so that
 * references stay right when modules are added or moved. An id that names no module is an
 * error, reported with its line, unless `lenient`, when it becomes "Module ?".
 *
 * `self` is the id of the module the file belongs to, and a reference to it is an error: it
 * expands to the number of the module the reader is already in, so "([[engine-administration]]'s
 * systemd lesson)" renders as "(Module 21's systemd lesson)" inside Module 21. Say "this module's
 * systemd lesson" instead, which needs no reference at all.
 */
export function expandModuleRefs(src: string, file: string, numbers: ReadonlyMap<string, number>, lenient = false, self?: string): string {
  if (!src.includes("[[")) return src
  return src
    .split("\n")
    .map((line, i) =>
      line.replace(REF, (_, id: string) => {
        if (id === self && !lenient) {
          throw new ContentError(file, i + 1, `[[${id}]] is the module this file is already in; write "this module's …" instead`)
        }
        const n = numbers.get(id)
        if (n !== undefined) return `Module ${n}`
        if (lenient) return "Module ?"
        throw new ContentError(file, i + 1, `[[${id}]] names no module in course.yaml`)
      }),
    )
    .join("\n")
}
