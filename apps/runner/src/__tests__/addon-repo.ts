/**
 * A repo of its own for the runner's tests: the linux profile, and its docker and rust add-ons,
 * each with a file of its own and scripts that name it. Each call writes a new one; `cleanRepos`
 * removes them.
 */
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { type LoadedProfile, loadProfiles } from "../profiles"

export const DIGEST = `sha256:${"f".repeat(64)}`
export const LINUX = `name: linux
title: Linux
description: The machine.
base: ubuntu:26.04@${DIGEST}
prepare: echo linux
entrypoint: [sleep, infinity]
shell: [bash]
volumes: [/var/lib/docker]
resources: { memory: 2048, cpus: 2 }
nodes: { default: 1, max: 3 }
ready: { run: echo base }
reset: echo profile-reset
`
/** an add-on whose scripts name it, so a test can tell its execs apart, and whose ready check gives up after a second; `extra` adds lines */
export const addon = (name: string, extra = "") => `name: ${name}
title: ${name[0].toUpperCase()}${name.slice(1)}
description: The ${name} add-on.
install: echo install-${name}
remove: echo remove-${name}
files: files/
ready: { run: echo ready-${name}, timeout: 1 }
reset: echo reset-${name}
${extra}`

const roots: string[] = []
export function cleanRepos() {
  for (const r of roots.splice(0)) fs.rmSync(r, { recursive: true, force: true })
}

/**
 * the repo, loaded as the runner loads it: `linux` replaces the profile, `extra` adds lines to an
 * add-on, `conf` replaces an add-on's file, and `others` adds profiles
 */
export function addonRepo(
  opts: { linux?: string; extra?: Record<string, string>; conf?: Record<string, string>; others?: Record<string, string> } = {},
): Map<string, LoadedProfile> {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "sy-repo-"))
  roots.push(root)
  const write = (rel: string, text: string) => {
    fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true })
    fs.writeFileSync(path.join(root, rel), text)
  }
  write("sandboxes/linux/profile.yaml", opts.linux ?? LINUX)
  for (const name of ["docker", "rust"]) {
    write(`sandboxes/linux/addons/${name}/addon.yaml`, addon(name, opts.extra?.[name]))
    write(`sandboxes/linux/addons/${name}/files/etc/${name}.conf`, opts.conf?.[name] ?? name)
  }
  for (const [name, yaml] of Object.entries(opts.others ?? {})) write(`sandboxes/${name}/profile.yaml`, yaml)
  return loadProfiles(root)
}

export function linuxOf(profiles: Map<string, LoadedProfile>) {
  const lp = profiles.get("linux")
  if (!lp) throw new Error("the linux profile is missing")
  return lp
}
