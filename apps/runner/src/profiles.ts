/**
 * The sandbox profiles in this repo, with the files each one copies into its image and
 * a hash of the whole recipe. The hash is the image tag, so editing a profile or one of
 * its files rebuilds the image on the next start.
 */
import crypto from "node:crypto"
import fs from "node:fs"
import path from "node:path"

import { readProfiles } from "@switchyard/kit/fs"
import type { Profile } from "@switchyard/kit/profile"

export interface ProfileFile {
  /** posix path relative to the image root */
  name: string
  content: Uint8Array
  mode: number
}

export interface LoadedProfile {
  profile: Profile
  dir: string
  files: ProfileFile[]
  hash: string
}

/** sha256 over base, prepare, entrypoint and every file (sorted by name); first 12 hex chars */
export function profileHash(p: Profile, files: ProfileFile[]): string {
  const h = crypto.createHash("sha256")
  h.update(`${p.base}\0${p.prepare}\0${JSON.stringify(p.entrypoint)}\0`)
  for (const f of [...files].sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0))) {
    h.update(`${f.name}\0${f.mode.toString(8)}\0${f.content.length}\0`)
    h.update(f.content)
  }
  return h.digest("hex").slice(0, 12)
}

function readFiles(dir: string): ProfileFile[] {
  if (!fs.existsSync(dir)) throw new Error(`${dir}: the profile's files folder does not exist`)
  const out: ProfileFile[] = []
  for (const e of fs.readdirSync(dir, { recursive: true, withFileTypes: true })) {
    if (!e.isFile()) continue
    const full = path.join(e.parentPath, e.name)
    // executable or not: the checkout's umask must not change the image
    const mode = fs.statSync(full).mode & 0o111 ? 0o755 : 0o644
    out.push({ name: path.relative(dir, full).split(path.sep).join("/"), content: fs.readFileSync(full), mode })
  }
  return out.sort((a, b) => (a.name < b.name ? -1 : 1))
}

export function loadProfiles(root: string): Map<string, LoadedProfile> {
  const out = new Map<string, LoadedProfile>()
  for (const [name, { dir, ...profile }] of readProfiles(root)) {
    const files = profile.files ? readFiles(path.resolve(dir, profile.files)) : []
    out.set(name, { profile, dir, files, hash: profileHash(profile, files) })
  }
  return out
}
