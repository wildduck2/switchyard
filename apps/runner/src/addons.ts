/**
 * The add-ons of the repo's profiles, as the runner installs them: each with its files, a hash of
 * its install and files, and the environment its scripts run in.
 */
import crypto from "node:crypto"

import type { Addon } from "@switchyard/kit/addon"
import type { ProfileFile } from "./profiles"

export interface LoadedAddon {
  addon: Addon
  /** the profile it belongs to */
  profile: string
  dir: string
  files: ProfileFile[]
  /** sha256 over `install` and every file, sorted by name; first 12 hex chars */
  hash: string
}

/**
 * The volume add-ons keep their downloads and stashes in, a folder per add-on, mounted in every
 * node and level build. It is never part of an image, so turning an add-on on again downloads
 * nothing it has fetched before.
 */
export const ADDON_CACHE = { volume: "switchyard-addons", path: "/var/cache/switchyard" }

export function addonHash(a: Addon, files: ProfileFile[]): string {
  const h = crypto.createHash("sha256")
  h.update(`${a.install}\0`)
  for (const f of [...files].sort((x, y) => (x.name < y.name ? -1 : x.name > y.name ? 1 : 0))) {
    h.update(`${f.name}\0${f.mode.toString(8)}\0${f.content.length}\0`)
    h.update(f.content)
  }
  return h.digest("hex").slice(0, 12)
}

/** no add-on's files may land where the profile's or another add-on's do: removing them would delete those */
export function checkOverlap(profile: { name: string; files: ProfileFile[] }, addons: LoadedAddon[]) {
  const owner = new Map<string, string>(profile.files.map((f) => [f.name, `the ${profile.name} profile`]))
  for (const la of addons)
    for (const f of la.files) {
      const other = owner.get(f.name)
      if (other) throw new Error(`${la.dir}: the ${la.addon.name} add-on's /${f.name} is also ${other}'s`)
      owner.set(f.name, `the ${la.addon.name} add-on`)
    }
}

/** the PATH builds and add-ons run with: the base's helpers first */
export const SANDBOX_PATH = "/usr/local/lib/sandbox:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

/** the environment an add-on's scripts run with */
export function addonEnv(la: LoadedAddon): string[] {
  return [
    `SANDBOX_CACHE=${ADDON_CACHE.path}/${la.addon.name}`,
    `SANDBOX_ADDON_HASH=${la.hash}`,
    `PATH=${SANDBOX_PATH}`,
    "DEBIAN_FRONTEND=noninteractive",
    "HOME=/root",
  ]
}

/**
 * `install` between a time mark and a sweep: the downloads in $SANDBOX_CACHE/files that the install
 * did not touch are ones no version of the add-on uses now, as the base's build does with its own
 */
export function installScript(la: LoadedAddon): string {
  return [
    'mkdir -p "$SANDBOX_CACHE/files" && touch "$SANDBOX_CACHE/.start"',
    la.addon.install,
    'find "$SANDBOX_CACHE/files" -type f ! -newer "$SANDBOX_CACHE/.start" -delete',
    'rm -f "$SANDBOX_CACHE/.start"',
  ].join("\n")
}

/**
 * The command that deletes, in a node, the cache folders of add-ons the repo no longer has: the
 * volume outlives them, and nothing else would. The folders of the add-ons in `keep` stay.
 */
export function cacheSweep(keep: readonly string[], dir = ADDON_CACHE.path): string[] {
  const script = 'cd "$1" 2>/dev/null || exit 0; shift; for d in *; do [ -d "$d" ] || continue; case " $* " in *" $d "*) ;; *) rm -rf -- "$d" ;; esac; done'
  return ["sh", "-c", script, "sh", dir, ...keep]
}
