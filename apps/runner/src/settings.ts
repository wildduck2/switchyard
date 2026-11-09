/**
 * What the sandbox has on: the add-ons wanted per profile, the ones the learner's lessons asked for,
 * in settings.json beside runner.json.
 * The file is the learner's as much as the runner's, so a broken one reads as nothing wanted and
 * the next save writes it whole again, with every other key it had.
 */
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

/** the add-on names wanted, per profile */
export type Wanted = Record<string, string[]>

export interface WantedStore {
  load(): Wanted
  save(w: Wanted): void
}

/** ~/.config/switchyard, or $XDG_CONFIG_HOME/switchyard */
export const configDir = () => path.join(process.env.XDG_CONFIG_HOME ?? path.join(os.homedir(), ".config"), "switchyard")

const isNames = (v: unknown): v is string[] => Array.isArray(v) && v.every((x) => typeof x === "string")

/** the file as an object, or {} when it is missing or is not one */
function readObject(file: string): Record<string, unknown> {
  try {
    const v = JSON.parse(fs.readFileSync(file, "utf8")) as unknown
    return v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : {}
  } catch {
    return {}
  }
}

export function fileStore(file = path.join(configDir(), "settings.json")): WantedStore {
  return {
    load() {
      const a = readObject(file).addons
      if (!a || typeof a !== "object" || Array.isArray(a)) return {}
      return Object.fromEntries(Object.entries(a).filter((e): e is [string, string[]] => isNames(e[1])))
    },
    save(w) {
      fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 })
      // a rename is whole: a crash leaves the old file or the new one, never half of one
      const tmp = `${file}.${process.pid}.tmp`
      fs.writeFileSync(tmp, `${JSON.stringify({ ...readObject(file), addons: w }, null, 2)}\n`, { mode: 0o600 })
      fs.renameSync(tmp, file)
    },
  }
}

/** a store in memory: the tests', and the default of a Sandbox made without one */
export function memoryStore(init: Wanted = {}): WantedStore & { saved: Wanted[] } {
  let now = structuredClone(init)
  const saved: Wanted[] = []
  return {
    saved,
    load: () => structuredClone(now),
    save(w) {
      now = structuredClone(w)
      saved.push(structuredClone(w))
    },
  }
}

/** the sets with only the profiles and add-ons the repo has, each sorted once; a set left empty goes */
export function dropUnknown(w: Wanted, profiles: ReadonlyMap<string, { addons: readonly { addon: { name: string } }[] }>): Wanted {
  const out: Wanted = {}
  for (const [p, names] of Object.entries(w)) {
    const known = new Set(profiles.get(p)?.addons.map((a) => a.addon.name))
    const keep = [...new Set(names.filter((n) => known.has(n)))].sort()
    if (keep.length) out[p] = keep
  }
  return out
}
