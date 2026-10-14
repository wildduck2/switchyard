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
/**
 * the linux profile built in stages: the system copies in no files, the editor the one it runs,
 * and the last one the rest
 */
export const STAGED = LINUX.replace(
  "prepare: echo linux\n",
  `prepare:
  - name: system
    run: echo system
  - name: editor
    files: [usr/local/lib/sandbox/get]
    run: echo editor
  - name: tidy
    run: echo tidy
files: files/
`,
)
/** the staged profile's files: the one its editor stage runs, and one no stage names */
export const STAGED_FILES: Record<string, string> = { "usr/local/lib/sandbox/get": "get", "etc/motd": "motd" }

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
 * the repo, loaded as the runner loads it: `linux` replaces the profile, `files` gives it files,
 * `extra` adds lines to an add-on, `conf` replaces an add-on's file, and `others` adds profiles
 */
export function addonRepo(
  opts: { linux?: string; files?: Record<string, string>; extra?: Record<string, string>; conf?: Record<string, string>; others?: Record<string, string> } = {},
): Map<string, LoadedProfile> {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "sy-repo-"))
  roots.push(root)
  const write = (rel: string, text: string) => {
    fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true })
    fs.writeFileSync(path.join(root, rel), text)
  }
  write("sandboxes/linux/profile.yaml", opts.linux ?? LINUX)
  for (const [rel, text] of Object.entries(opts.files ?? {})) write(`sandboxes/linux/files/${rel}`, text)
  for (const name of ["docker", "rust"]) {
    write(`sandboxes/linux/addons/${name}/addon.yaml`, addon(name, opts.extra?.[name]))
    write(`sandboxes/linux/addons/${name}/files/etc/${name}.conf`, opts.conf?.[name] ?? name)
  }
  for (const [name, yaml] of Object.entries(opts.others ?? {})) write(`sandboxes/${name}/profile.yaml`, yaml)
  return loadProfiles(root)
}

/** the staged linux profile's repo, with its files; `opts` as addonRepo's */
export const stagedRepo = (opts: Parameters<typeof addonRepo>[0] = {}) => addonRepo({ linux: STAGED, files: STAGED_FILES, ...opts })

export function linuxOf(profiles: Map<string, LoadedProfile>) {
  const lp = profiles.get("linux")
  if (!lp) throw new Error("the linux profile is missing")
  return lp
}
