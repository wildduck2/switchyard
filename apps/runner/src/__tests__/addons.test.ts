import { afterEach, expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { addonEnv, cacheSweep, installScript } from "../addons"
import { loadProfiles } from "../profiles"

const PROFILE = `name: linux
title: Linux
description: The machine.
base: ubuntu:26.04
prepare: "true"
files: files/
entrypoint: [sleep, infinity]
shell: [bash]
ready: { run: "true" }
reset: "true"
`
const TOOL = `name: tool
title: Tool
description: A tool.
install: echo installing
remove: echo removing
files: files/
ready: { run: tool --version }
`
let root = ""
afterEach(() => {
  if (root) fs.rmSync(root, { recursive: true, force: true })
  root = ""
})

/** a repo with the linux profile, its files, and the tool add-on with these files */
function repo(addon = TOOL, files: Record<string, string> = { "etc/tool.conf": "on" }, profileFiles: Record<string, string> = { "etc/motd": "hi" }) {
  root ||= fs.mkdtempSync(path.join(os.tmpdir(), "sy-addon-"))
  const write = (dir: string, all: Record<string, string>) => {
    for (const [name, content] of Object.entries(all)) {
      fs.mkdirSync(path.dirname(path.join(dir, name)), { recursive: true })
      fs.writeFileSync(path.join(dir, name), content)
    }
  }
  const p = path.join(root, "sandboxes", "linux")
  write(p, { "profile.yaml": PROFILE, "addons/tool/addon.yaml": addon })
  write(path.join(p, "files"), profileFiles)
  write(path.join(p, "addons", "tool", "files"), files)
  return loadProfiles(root)
}
const tool = (profiles: ReturnType<typeof loadProfiles>) => {
  const la = profiles.get("linux")?.addons[0]
  if (!la) throw new Error("the tool add-on is missing")
  return la
}

it("loads a profile's add-ons with their files", () => {
  const la = tool(repo())
  expect(la.profile).toBe("linux")
  expect(la.addon.title).toBe("Tool")
  expect(la.files.map((f) => f.name)).toEqual(["etc/tool.conf"])
})
it("hashes an add-on's install and files, not its title", () => {
  const before = tool(repo()).hash
  expect(tool(repo(TOOL.replace("title: Tool", "title: The tool"))).hash).toBe(before)
  expect(tool(repo(TOOL.replace("echo installing", "echo installing v2"))).hash).not.toBe(before)
  expect(tool(repo(TOOL, { "etc/tool.conf": "off" })).hash).not.toBe(before)
})
it("refuses add-on files that land on the profile's", () => {
  expect(() => repo(TOOL, { "etc/motd": "mine" })).toThrow("/etc/motd is also the linux profile's")
})
it("names its cache, its hash and the helpers' folder to its scripts", () => {
  const la = tool(repo())
  expect(addonEnv(la)).toEqual([
    "SANDBOX_CACHE=/var/cache/switchyard/tool",
    `SANDBOX_ADDON_HASH=${la.hash}`,
    "PATH=/usr/local/lib/sandbox:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
    "DEBIAN_FRONTEND=noninteractive",
    "HOME=/root",
  ])
})
it("runs the install between the cache's time mark and the sweep of the downloads it did not use", () => {
  expect(installScript(tool(repo())).split("\n")).toEqual([
    'mkdir -p "$SANDBOX_CACHE/files" && touch "$SANDBOX_CACHE/.start"',
    "echo installing",
    'find "$SANDBOX_CACHE/files" -type f ! -newer "$SANDBOX_CACHE/.start" -delete',
    'rm -f "$SANDBOX_CACHE/.start"',
  ])
})
it("sweeps the cache folders of add-ons the repo no longer has, and nothing else", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "sy-cache-"))
  try {
    for (const d of ["docker/files", "rust", "go/files", "old"]) fs.mkdirSync(path.join(dir, d), { recursive: true })
    fs.writeFileSync(path.join(dir, "notes.txt"), "kept")
    expect(Bun.spawnSync(cacheSweep(["docker", "rust"], dir)).exitCode).toBe(0)
    expect(fs.readdirSync(dir).sort()).toEqual(["docker", "notes.txt", "rust"])
    // a node that never mounted the cache has no folder to sweep
    expect(Bun.spawnSync(cacheSweep([], path.join(dir, "none"))).exitCode).toBe(0)
  } finally {
    fs.rmSync(dir, { recursive: true, force: true })
  }
})
