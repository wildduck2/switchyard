import { describe, expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { parseProfile } from "@switchyard/kit/profile"

import { accountEnv, accountOf, ownerOf, ROOT, WRITE_SCRIPT } from "../accounts"

const profile = (extra = "") =>
  parseProfile(
    `name: linux\ntitle: Linux\ndescription: L.\nbase: ubuntu\nprepare: "true"\nentrypoint: [sleep, infinity]\nshell: [bash, -l]\nready: { run: "true" }\nreset: "true"\n${extra}`,
    "p.yaml",
  )

describe("accountOf", () => {
  it("is the profile's user in their home, and root when root is asked for", () => {
    const p = profile("user: learner\n")
    expect(accountOf(p)).toEqual({ user: "learner", home: "/home/learner" })
    expect(accountOf(p, "user")).toEqual({ user: "learner", home: "/home/learner" })
    expect(accountOf(p, "root")).toEqual(ROOT)
  })
  it("is root for a profile without a user", () => {
    expect(accountOf(profile())).toEqual({ user: "root", home: "/root" })
    expect(accountOf(profile(), "root")).toEqual(ROOT)
  })
})

it("sets what a login sets", () => {
  expect(accountEnv({ user: "learner", home: "/home/learner" })).toEqual(["HOME=/home/learner", "USER=learner", "LOGNAME=learner"])
})

describe("ownerOf", () => {
  const learner = { user: "learner", home: "/home/learner" }
  it("gives the user what is in their home, and nothing outside it", () => {
    expect(ownerOf("/home/learner/lab/a.rs", learner)).toBe("learner")
    expect(ownerOf("/home/learner/.bashrc", learner)).toBe("learner")
    expect(ownerOf("/etc/motd", learner)).toBe("")
    expect(ownerOf("/home/learner", learner)).toBe("")
    expect(ownerOf("/home/learnerx/a", learner)).toBe("")
  })
  it("follows .. before it decides, so no path climbs out of the home and takes the user along", () => {
    expect(ownerOf("/home/learner/../../etc/x", learner)).toBe("")
    expect(ownerOf("/home/learner/lab/../a", learner)).toBe("learner")
  })
  it("gives root nothing to change", () => {
    expect(ownerOf("/root/lab/a", ROOT)).toBe("")
  })
})

describe("WRITE_SCRIPT", () => {
  // run on this machine, with a chown on the PATH that logs what it is asked to do
  function run(rel: string, owner: string) {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "sy-write-"))
    try {
      fs.mkdirSync(path.join(root, "bin"))
      fs.mkdirSync(path.join(root, "lab"))
      fs.writeFileSync(path.join(root, "bin/chown"), `#!/bin/sh\necho "chown $*" >>"${root}/log"\n`, { mode: 0o755 })
      const file = path.join(root, rel)
      const r = Bun.spawnSync(["/bin/sh", "-c", WRITE_SCRIPT, "sh", file, "hi", "600", owner], { env: { PATH: `${root}/bin:/usr/bin:/bin` } })
      const log = fs.existsSync(path.join(root, "log")) ? fs.readFileSync(path.join(root, "log"), "utf8").trim().split("\n") : []
      return {
        code: r.exitCode,
        content: fs.readFileSync(file, "utf8"),
        mode: (fs.statSync(file).mode & 0o777).toString(8),
        chowns: log.map((l) => l.split(root).join("<root>")),
      }
    } finally {
      fs.rmSync(root, { recursive: true, force: true })
    }
  }
  it("gives the owner the file, when its folder was there", () => {
    expect(run("lab/a.txt", "learner")).toEqual({ code: 0, content: "hi", mode: "600", chowns: ["chown -R learner: <root>/lab/a.txt"] })
  })
  it("gives the owner every folder it made, from the highest one down", () => {
    expect(run("lab/a/b/c.txt", "learner").chowns).toEqual(["chown -R learner: <root>/lab/a"])
  })
  it("changes no owner without one", () => {
    expect(run("lab/a/b/c.txt", "")).toEqual({ code: 0, content: "hi", mode: "600", chowns: [] })
  })
})
