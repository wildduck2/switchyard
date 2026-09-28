import { ContentError } from "./errors"

const REF = /\[\[([a-z0-9][a-z0-9-]*)\]\]/g

/**
 * Expands `[[module-id]]` to "Module N", N being the module's place in the outline, so that
 * references stay right when modules are added or moved. An id that names no module is an
 * error, reported with its line, unless `lenient`, when it becomes "Module ?".
 */
export function expandModuleRefs(src: string, file: string, numbers: ReadonlyMap<string, number>, lenient = false): string {
  if (!src.includes("[[")) return src
  return src
    .split("\n")
    .map((line, i) =>
      line.replace(REF, (_, id: string) => {
        const n = numbers.get(id)
        if (n !== undefined) return `Module ${n}`
        if (lenient) return "Module ?"
        throw new ContentError(file, i + 1, `[[${id}]] names no module in course.yaml`)
      }),
    )
    .join("\n")
}
