/**
 * Snapshots: the image a start runs is the profile's image with the add-ons that are on, one
 * image level per add-on, in name order, each built on the one below. A level's tag hashes the
 * image below it and its add-on's hash, so a change to the profile or to an add-on rebuilds that
 * level and every one above it, and Rust alone is a level of its own, apart from Rust on Docker.
 */
import crypto from "node:crypto"

import type { LoadedAddon } from "./addons"
import { imageTag, type LoadedProfile } from "./profiles"

export interface Level {
  addon: LoadedAddon
  /** the image it is built on: the profile's, or the level below */
  from: string
  tag: string
  /** the add-ons in it, this one included, in name order */
  names: string[]
}

/** the levels of the snapshot with these add-ons on, the lowest first; none for the profile alone */
export function snapshotOf(lp: LoadedProfile, names: readonly string[]): Level[] {
  const levels: Level[] = []
  let from = imageTag(lp)
  for (const la of lp.addons) {
    if (!names.includes(la.addon.name)) continue
    const hash = crypto.createHash("sha256").update(`${from}\0${la.addon.name}\0${la.hash}`).digest("hex").slice(0, 12)
    const tag = `switchyard-sandbox-${lp.profile.name}:${hash}`
    levels.push({ addon: la, from, tag, names: [...(levels.at(-1)?.names ?? []), la.addon.name] })
    from = tag
  }
  return levels
}

/** the image a start with these add-ons on runs */
export const snapshotTag = (lp: LoadedProfile, names: readonly string[]) => snapshotOf(lp, names).at(-1)?.tag ?? imageTag(lp)
