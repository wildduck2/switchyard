/**
 * Add-ons: `sandboxes/<profile>/addons/<name>/addon.yaml` says how to install something into the
 * running nodes of that profile and how to take it off them again. The runner only installs
 * add-ons it finds in the repo, so a page names an add-on, never a script.
 */
import { ContentError } from "./compiler/errors"
import { type Obj, str, yamlAt } from "./compiler/yaml"

export interface Addon {
  name: string
  title: string
  description: string
  /** sh script that installs it, as root */
  install: string
  /** sh script that undoes every change `install` made; the runner deletes the add-on's files first */
  remove: string
  /** folder next to addon.yaml whose tree is copied to / before `install` */
  files?: string
  /** exits 0 once the add-on works, printing its version */
  ready: { run: string; timeout: number }
  /** run on every node by a soft reset, before the profile's own */
  reset?: string
  /** MiB per node it needs, when that is more than the profile's */
  memory?: number
}

export const ADDON_NAME = /^[a-z][a-z0-9-]*$/
const KEYS = new Set(["name", "title", "description", "install", "remove", "files", "ready", "reset", "memory"])
const READY_KEYS = new Set(["run", "timeout"])

const whole = (v: unknown, min: number, max: number): v is number => typeof v === "number" && Number.isInteger(v) && v >= min && v <= max

export function parseAddon(src: string, file: string): Addon {
  const o = yamlAt(src, file, 1)
  for (const k of Object.keys(o)) if (!KEYS.has(k)) throw new ContentError(file, null, `unknown key "${k}"`)
  const name = str(o, "name", file, null)
  if (!ADDON_NAME.test(name)) throw new ContentError(file, null, `name "${name}" must be lowercase letters, digits and dashes`)
  const r = o.ready
  if (!r || typeof r !== "object" || Array.isArray(r)) throw new ContentError(file, null, `"ready" must be { run, timeout }`)
  for (const k of Object.keys(r)) if (!READY_KEYS.has(k)) throw new ContentError(file, null, `ready: unknown key "${k}"`)
  const timeout = (r as Obj).timeout ?? 60
  if (!whole(timeout, 1, 600)) throw new ContentError(file, null, `"ready.timeout" must be a whole number of seconds from 1 to 600`)
  if (o.memory !== undefined && !whole(o.memory, 128, 65_536)) throw new ContentError(file, null, `"memory" must be a whole number of MiB from 128 to 65536`)
  const files = str(o, "files", file, null, false)
  const reset = str(o, "reset", file, null, false)
  return {
    name,
    title: str(o, "title", file, null),
    description: str(o, "description", file, null),
    install: str(o, "install", file, null),
    remove: str(o, "remove", file, null),
    ...(files ? { files } : {}),
    ready: { run: str(r as Obj, "run", file, null), timeout },
    ...(reset ? { reset } : {}),
    ...(o.memory !== undefined ? { memory: o.memory as number } : {}),
  }
}
