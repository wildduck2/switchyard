/** Filesystem helpers shared by the Vite plugin, the CLI and the runner (kit/src stays fs-free). */
import fs from "node:fs"
import path from "node:path"

import type { Fs } from "../src/build"
import { type Profile, parseProfile } from "../src/profile"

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
 * In a checkout that is the repo root. In the published runner it is the package root,
 * where `sandboxes/` ships beside the bundle — which is why this looks for the folder it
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

/** every `sandboxes/<name>/profile.yaml` under the repo root, keyed by name */
export function readProfiles(root: string): Map<string, Profile & { dir: string }> {
  const out = new Map<string, Profile & { dir: string }>()
  const base = path.join(root, "sandboxes")
  if (!fs.existsSync(base)) return out
  for (const d of fs.readdirSync(base, { withFileTypes: true })) {
    const file = path.join(base, d.name, "profile.yaml")
    if (!d.isDirectory() || !fs.existsSync(file)) continue
    const rel = path.relative(root, file)
    const p = parseProfile(fs.readFileSync(file, "utf8"), rel)
    if (p.name !== d.name) throw new Error(`${rel}: name "${p.name}" must match its folder "${d.name}"`)
    out.set(p.name, { ...p, dir: path.join(base, d.name) })
  }
  return out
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
