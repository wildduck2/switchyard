/** Filesystem helpers shared by the Vite plugin, the CLI and the runner (kit/src stays fs-free). */
import fs from "node:fs"
import path from "node:path"

import { type Addon, parseAddon } from "../src/addon"
import type { Fs } from "../src/build"
import { type Profile, parseProfile, profileExtends } from "../src/profile"

export type AddonEntry = Addon & { dir: string }
export type ProfileEntry = Profile & { dir: string; addons: AddonEntry[] }

/** the nearest folder at or above `from` whose package.json declares workspaces */
export function findRoot(from: string): string {
  let dir = path.resolve(from)
  for (;;) {
    const pkg = path.join(dir, "package.json")
    if (fs.existsSync(pkg) && (JSON.parse(fs.readFileSync(pkg, "utf8")) as { workspaces?: unknown }).workspaces) return dir
    const up = path.dirname(dir)
    if (up === dir) throw new Error(`no workspace root above ${from}`)
    dir = up
  }
}

/**
 * the nearest folder at or above `from` that holds a `sandboxes/`.
 *
 * In a checkout that is the repo root. In the published runner it is `dist/`, where
 * `sandboxes/` ships beside the bundle — which is why this looks for the folder it
 * actually needs rather than for a workspace root, as `findRoot` does.
 */
export function findProfileRoot(from: string): string {
  let dir = path.resolve(from)
  for (;;) {
    if (fs.existsSync(path.join(dir, "sandboxes"))) return dir
    const up = path.dirname(dir)
    if (up === dir) throw new Error(`no sandboxes/ folder at or above ${from}`)
    dir = up
  }
}

/** a profile's add-ons, `addons/<name>/addon.yaml` in its folder, sorted by name */
function readAddons(root: string, dir: string): AddonEntry[] {
  const base = path.join(dir, "addons")
  if (!fs.existsSync(base)) return []
  const out: AddonEntry[] = []
  for (const d of fs.readdirSync(base, { withFileTypes: true })) {
    const file = path.join(base, d.name, "addon.yaml")
    if (!d.isDirectory() || !fs.existsSync(file)) continue
    const rel = path.relative(root, file)
    const a = parseAddon(fs.readFileSync(file, "utf8"), rel)
    if (a.name !== d.name) throw new Error(`${rel}: name "${a.name}" must match its folder "${d.name}"`)
    out.push({ ...a, dir: path.join(base, d.name) })
  }
  return out.sort((a, b) => (a.name < b.name ? -1 : 1))
}

/**
 * Every profile in `sandboxes/`, keyed by name and sorted by it. A profile that extends another
 * is parsed after it, with the settings it leaves out taken from it.
 */
export function readProfiles(root: string): Map<string, ProfileEntry> {
  const base = path.join(root, "sandboxes")
  const found = new Map<string, { rel: string; dir: string; src: string; parent?: string }>()
  if (fs.existsSync(base))
    for (const d of fs.readdirSync(base, { withFileTypes: true })) {
      const file = path.join(base, d.name, "profile.yaml")
      if (!d.isDirectory() || !fs.existsSync(file)) continue
      const rel = path.relative(root, file)
      const src = fs.readFileSync(file, "utf8")
      found.set(d.name, { rel, dir: path.join(base, d.name), src, parent: profileExtends(src, rel) })
    }
  const done = new Map<string, ProfileEntry>()
  const load = (folder: string, chain: string[]): ProfileEntry => {
    const have = done.get(folder)
    if (have) return have
    const f = found.get(folder)
    if (!f) throw new Error(`no profile in sandboxes/${folder}`)
    if (chain.includes(folder)) throw new Error(`${f.rel}: "extends" makes a loop: ${[...chain.slice(chain.indexOf(folder)), folder].join(" → ")}`)
    if (f.parent && !found.has(f.parent)) throw new Error(`${f.rel}: "extends: ${f.parent}" names no profile in sandboxes/`)
    const parent = f.parent ? load(f.parent, [...chain, folder]) : undefined
    const p = parseProfile(f.src, f.rel, parent)
    if (p.name !== folder) throw new Error(`${f.rel}: name "${p.name}" must match its folder "${folder}"`)
    const out: ProfileEntry = { ...p, dir: f.dir, addons: readAddons(root, f.dir) }
    done.set(folder, out)
    return out
  }
  for (const folder of [...found.keys()].sort()) load(folder, [])
  // a page names an add-on without its profile in places, such as a lesson's link, so a name means one add-on
  const owner = new Map<string, string>()
  for (const p of [...done.values()].sort((a, b) => (a.name < b.name ? -1 : 1)))
    for (const a of p.addons) {
      const other = owner.get(a.name)
      if (other) throw new Error(`${path.relative(root, path.join(a.dir, "addon.yaml"))}: the add-on name "${a.name}" is taken by the ${other} profile's`)
      owner.set(a.name, p.name)
    }
  return new Map([...done].sort(([a], [b]) => (a < b ? -1 : 1)))
}

/** a course folder as the build entry reads it: posix paths, no node_modules */
export function dirFs(dir: string): Fs {
  return {
    files: () =>
      (fs.readdirSync(dir, { recursive: true, withFileTypes: true }) as fs.Dirent[])
        .filter((d) => d.isFile())
        .map((d) => path.relative(dir, path.join(d.parentPath, d.name)).split(path.sep).join("/"))
        .filter((rel) => !rel.split("/").includes("node_modules"))
        .sort(),
    read: (rel) => fs.readFileSync(path.join(dir, rel), "utf8"),
  }
}
