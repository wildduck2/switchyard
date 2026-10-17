import { afterEach, expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { findRoot } from "@switchyard/kit/fs"

const STASH = path.join(findRoot(import.meta.dir), "sandboxes/linux/files/usr/local/lib/sandbox/stash")
const roots: string[] = []
afterEach(() => {
  for (const r of roots.splice(0)) fs.rmSync(r, { recursive: true, force: true })
})

/** an add-on cache holding these stashes, each so many seconds old, and `stash seed` run on it with a tar and a zstd that log what they are asked */
function seedFrom(stashes: Record<string, number>) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "sy-stash-"))
  roots.push(root)
  const bin = path.join(root, "bin")
  const cache = path.join(root, "cache")
  fs.mkdirSync(bin)
  fs.mkdirSync(cache)
  for (const tool of ["tar", "zstd"]) fs.writeFileSync(path.join(bin, tool), `#!/bin/sh\necho "${tool} $*" >>"${root}/log"\n`, { mode: 0o755 })
  const now = Date.now() / 1000
  for (const [name, age] of Object.entries(stashes)) {
    fs.writeFileSync(path.join(cache, name), "x")
    fs.utimesSync(path.join(cache, name), now - age, now - age)
  }
  const r = Bun.spawnSync(["/bin/sh", STASH, "seed", "s,^root/,home/learner/,"], {
    env: { PATH: `${bin}:/usr/bin:/bin`, SANDBOX_CACHE: cache, SANDBOX_ADDON_HASH: "new" },
    stderr: "pipe",
  })
  const log = fs.existsSync(path.join(root, "log")) ? fs.readFileSync(path.join(root, "log"), "utf8").trim().split("\n") : []
  return { code: r.exitCode, log: log.map((l) => l.split(cache).join("<cache>")) }
}

// each of these spawns a shell, which spawns two more: the default 5 seconds is a bet on how
// busy the machine is, and a lost bet kills the shell halfway and reads the half-written log
it("seeds from the newest complete stash of another version, its names changed as asked", () => {
  expect(seedFrom({ "stash-old.tar.zst": 300, "stash-older.tar.zst": 600, "stash-new.tar.zst": 10, "stash-newest.tar.zst.part": 5 })).toEqual({
    code: 0,
    log: ["zstd -tq <cache>/stash-old.tar.zst", "tar -C / --zstd --transform s,^root/,home/learner/, -xf <cache>/stash-old.tar.zst"],
  })
}, 30_000)

it("fails with no stash of another version, so the install builds everything", () => {
  expect(seedFrom({ "stash-new.tar.zst": 10, "stash-newest.tar.zst.part": 5 }).code).toBe(1)
  expect(seedFrom({}).code).toBe(1)
}, 30_000)
