/**
 * The sandbox profiles in this repo, with the files each one copies into its image and
 * a hash of the whole recipe. The hash is the image tag, so editing a profile or one of
 * its files rebuilds the image on the next start.
 */
import crypto from "node:crypto"
import fs from "node:fs"
import path from "node:path"

import { type AddonEntry, readProfiles } from "@switchyard/kit/fs"
import type { Profile } from "@switchyard/kit/profile"
import { addonHash, checkOverlap, type LoadedAddon } from "./addons"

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
  /** the profile's add-ons, sorted by name */
  addons: LoadedAddon[]
  /** what the image is built from: the base image's reference, or the parent profile's image tag */
  from: string
  /** the profile this one extends, loaded */
  parent?: LoadedProfile
  hash: string
}

/** sha256 over what the image is built from, prepare, entrypoint, volumes and every file (sorted by name); first 12 hex chars */
export function profileHash(p: Profile, files: ProfileFile[], from: string): string {
  const h = crypto.createHash("sha256")
  h.update(`${from}\0${p.prepare}\0${JSON.stringify(p.entrypoint)}\0`)
  // only when there are any, so a profile without volumes keeps the hash it had before they existed
  if (p.volumes.length) h.update(`volumes\0${JSON.stringify(p.volumes)}\0`)
  for (const f of [...files].sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0))) {
    h.update(`${f.name}\0${f.mode.toString(8)}\0${f.content.length}\0`)
    h.update(f.content)
  }
  return h.digest("hex").slice(0, 12)
}

/** the tag of a profile's image: its name and its hash */
export const imageTag = (lp: Pick<LoadedProfile, "profile" | "hash">) => `switchyard-sandbox-${lp.profile.name}:${lp.hash}`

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

function loadAddon(profile: string, e: AddonEntry): LoadedAddon {
  const { dir, ...addon } = e
  const files = addon.files ? readFiles(path.resolve(dir, addon.files)) : []
  return { addon, profile, dir, files, hash: addonHash(addon, files) }
}

/** the repo's profiles, each with its files and hash; a layer's hash covers its parent's, through `from` */
export function loadProfiles(root: string): Map<string, LoadedProfile> {
  const read = readProfiles(root)
  const out = new Map<string, LoadedProfile>()
  const load = (name: string): LoadedProfile => {
    const have = out.get(name)
    if (have) return have
    const r = read.get(name)
    if (!r) throw new Error(`no profile named ${name}`)
    const { dir, addons: entries, ...profile } = r
    const parent = profile.extends ? load(profile.extends) : undefined
    const files = profile.files ? readFiles(path.resolve(dir, profile.files)) : []
    const addons = entries.map((e) => loadAddon(profile.name, e))
    checkOverlap({ name: profile.name, files }, addons)
    const from = parent ? imageTag(parent) : (profile.base ?? "")
    const lp: LoadedProfile = { profile, dir, files, addons, from, parent, hash: profileHash(profile, files, from) }
    out.set(name, lp)
    return lp
  }
  for (const name of read.keys()) load(name)
  return new Map([...out].sort(([a], [b]) => (a < b ? -1 : 1)))
}
