import { parse as parseYaml } from "yaml"

import { ContentError } from "./errors"

export type Obj = Record<string, unknown>

export function yamlAt(src: string, file: string, line: number): Obj {
  try {
    const v = parseYaml(src)
    if (!v || typeof v !== "object" || Array.isArray(v)) throw new Error("expected a YAML mapping")
    return v as Obj
  } catch (e) {
    throw new ContentError(file, line, `invalid YAML: ${(e as Error).message}`)
  }
}

export const str = (o: Obj, k: string, file: string, line: number | null, required = true): string => {
  const v = o[k]
  if (v === undefined || v === null || v === "") {
    if (required) throw new ContentError(file, line, `missing "${k}"`)
    return ""
  }
  if (typeof v !== "string" && typeof v !== "number") throw new ContentError(file, line, `"${k}" must be text`)
  return String(v).replace(/\s+$/, "")
}

/** refuse a key the compiler does not read: a misspelled one would vanish from the page without a word */
export function known(o: Obj, keys: readonly string[], what: string, file: string, line: number | null) {
  for (const k of Object.keys(o)) if (!keys.includes(k)) throw new ContentError(file, line, `${what}: unknown key "${k}"; the keys are ${keys.join(", ")}`)
}

export const list = (o: Obj, k: string): unknown[] => {
  const v = o[k]
  if (v === undefined || v === null) return []
  return Array.isArray(v) ? v : [v]
}

/** a list of plain text entries; a stray "key: value" inside an entry would otherwise become an object */
export const texts = (o: Obj, k: string, file: string, line: number | null): string[] =>
  list(o, k).map((v, i) => {
    if (typeof v !== "string" && typeof v !== "number") throw new ContentError(file, line, `"${k}" entry ${i + 1} must be text (quote it if it contains ": ")`)
    return String(v)
  })

export function regexOk(p: string, file: string, line: number | null, what: string) {
  try {
    new RegExp(p)
  } catch (e) {
    throw new ContentError(file, line, `${what} is not a valid regular expression: ${(e as Error).message}`)
  }
}
