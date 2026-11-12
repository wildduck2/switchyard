/**
 * The sandbox profiles in this repo, with the files each one copies into its image, its
 * add-ons, and a hash of the whole recipe. The hash is the image tag, so editing a profile
 * or one of its files rebuilds the image on the next start.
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
  hash: string
}

/** sha256 over the base image, prepare, entrypoint, volumes and every file (sorted by name); first 12 hex chars */
export function profileHash(p: Profile, files: ProfileFile[]): string {
  const h = crypto.createHash("sha256")
  // a script as it is, so a profile with one keeps the hash it had before stages existed
  const prepare = typeof p.prepare === "string" ? p.prepare : JSON.stringify(p.prepare)
  h.update(`${p.base}\0${prepare}\0${JSON.stringify(p.entrypoint)}\0`)
  // only when there are any, so a profile without volumes keeps the hash it had before they existed
  if (p.volumes.length) h.update(`volumes\0${JSON.stringify(p.volumes)}\0`)
  for (const f of [...files].sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0))) {
    h.update(`${f.name}\0${f.mode.toString(8)}\0${f.content.length}\0`)
    h.update(f.content)
  }
  return h.digest("hex").slice(0, 12)
}

/** whether a stage's `files` entry names this file: the file itself, or a folder it is in */
export const covers = (entry: string, name: string) => (entry.endsWith("/") ? name.startsWith(entry) : name === entry)

/** every file a stage says it copies in is one of the profile's, or a folder some of them are in */
function checkStages(p: Profile, dir: string, files: ProfileFile[]) {
  if (typeof p.prepare === "string") return
  for (const s of p.prepare)
    for (const entry of s.files)
      if (!files.some((f) => covers(entry, f.name))) throw new Error(`${dir}: the ${s.name} stage copies in ${entry}, which is not in the profile's files`)
}

/** the tag of a profile's image: its name and its hash */
export const imageTag = (lp: Pick<LoadedProfile, "profile" | "hash">) => `switchyard-sandbox-${lp.profile.name}:${lp.hash}`

function readFiles(dir: string): ProfileFile[] {
  if (!fs.existsSync(dir)) throw new Error(`${dir}: the profile's files folder does not exist`)
  const out: ProfileFile[] = []
  for (const e of fs.readdirSync(dir, { recursive: true, withFileTypes: true })) {
    // a Syncthing conflict copy keeps its extension: a stale profile.d script would run at every login
    if (!e.isFile() || e.name.includes(".sync-conflict-")) continue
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

/** the repo's profiles, each with its files, its add-ons and its hash */
export function loadProfiles(root: string): Map<string, LoadedProfile> {
  const out = new Map<string, LoadedProfile>()
  for (const [name, { dir, addons: entries, ...profile }] of readProfiles(root)) {
    const files = profile.files ? readFiles(path.resolve(dir, profile.files)) : []
    checkStages(profile, dir, files)
    const addons = entries.map((e) => loadAddon(profile.name, e))
    checkOverlap({ name: profile.name, files }, addons)
    out.set(name, { profile, dir, files, addons, hash: profileHash(profile, files) })
  }
  return out
}
