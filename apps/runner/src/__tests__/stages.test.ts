import { afterEach, expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { imageTag } from "../profiles"
import { stageScript, stagesOf } from "../stages"
import { addonRepo, cleanRepos, DIGEST, linuxOf, STAGED, STAGED_FILES, stagedRepo } from "./addon-repo"

afterEach(cleanRepos)

const tagsOf = (opts: Parameters<typeof stagedRepo>[0] = {}) => stagesOf(linuxOf(stagedRepo(opts))).map((s) => s.tag)

it("builds a profile whose prepare is one script in one go: its image, on its base, with all its files and the build cache", () => {
  const lp = linuxOf(addonRepo())
  expect(stagesOf(lp)).toEqual([
    { name: "prepare", from: `ubuntu@${DIGEST}`, tag: imageTag(lp), script: "echo linux", env: ["SWITCHYARD_CACHE=/var/cache/switchyard"], files: [] },
  ])
})

it("puts each stage on the one below and the last as the profile's image, each with the files it names, and the last with the rest", () => {
  const lp = linuxOf(stagedRepo())
  const stages = stagesOf(lp)
  expect(stages.map((s) => s.name)).toEqual(["system", "editor", "tidy"])
  expect(stages.map((s) => s.from)).toEqual([`ubuntu@${DIGEST}`, stages[0].tag, stages[1].tag])
  expect(stages[0].tag).toMatch(/^switchyard-sandbox-linux:system-[0-9a-f]{12}$/)
  expect(stages[1].tag).toMatch(/^switchyard-sandbox-linux:editor-[0-9a-f]{12}$/)
  expect(stages[2].tag).toBe(imageTag(lp))
  expect(stages.map((s) => s.files.map((f) => f.name))).toEqual([[], ["usr/local/lib/sandbox/get"], ["etc/motd"]])
  expect(stages[1].script).toContain("\necho editor\n")
})

it("runs every stage with the profile's folder of the build cache, and the base's helpers on the PATH, as an add-on's install runs", () => {
  for (const s of stagesOf(linuxOf(stagedRepo())))
    expect(s.env).toEqual([
      "SWITCHYARD_CACHE=/var/cache/switchyard",
      "SANDBOX_CACHE=/var/cache/switchyard/linux",
      "PATH=/usr/local/lib/sandbox:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
      "DEBIAN_FRONTEND=noninteractive",
    ])
})

it("gives a stage, and every stage after it, a new tag when its script or its files change, and keeps the ones before it", () => {
  const first = tagsOf()
  const same = (tags: string[]) => tags.map((t, i) => t === first[i])
  expect(same(tagsOf({ linux: STAGED.replace("run: echo editor", "run: echo editor again") }))).toEqual([true, false, false])
  expect(same(tagsOf({ files: { ...STAGED_FILES, "usr/local/lib/sandbox/get": "get again" } }))).toEqual([true, false, false])
  // a file only the last stage copies in builds the last stage alone
  expect(same(tagsOf({ files: { ...STAGED_FILES, "etc/motd": "motd again" } }))).toEqual([true, true, false])
  expect(same(tagsOf({ linux: STAGED.replace("run: echo system", "run: echo system again") }))).toEqual([false, false, false])
})

/** a build cache of its own, with these downloads in it */
function cacheWith(...files: string[]) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "sy-cache-"))
  fs.mkdirSync(path.join(dir, "files"))
  for (const f of files) fs.writeFileSync(path.join(dir, "files", f), f)
  return dir
}
/** stage `i` of a profile with these stages, run as its build runs it, with `run` as its script */
function runStage(cache: string, names: string[], i: number, run: string) {
  const r = Bun.spawnSync(["sh", "-ec", stageScript(names, i, run)], { env: { PATH: process.env.PATH ?? "", SANDBOX_CACHE: cache }, stderr: "pipe" })
  if (r.exitCode !== 0) throw new Error(`stage ${names[i]}: ${r.stderr.toString()}`)
}
const downloads = (cache: string) => fs.readdirSync(path.join(cache, "files")).sort()
/** what `get` does to a download a stage uses: it touches it, or writes it when it is not there */
const get = (name: string) => `echo ${name} >"$SANDBOX_CACHE/files/${name}"`

it("keeps every download a stage of the image used, those of the stages the build reused among them, and drops the rest", () => {
  const cache = cacheWith("old.vsix")
  try {
    const names = ["system", "editor", "tidy"]
    runStage(cache, names, 0, "true")
    runStage(cache, names, 1, get("vscode.tar.gz"))
    runStage(cache, names, 2, "true")
    expect(downloads(cache)).toEqual(["vscode.tar.gz"])
    // the next build reuses the editor stage and runs the last one alone, which keeps VS Code
    runStage(cache, names, 2, "true")
    expect(downloads(cache)).toEqual(["vscode.tar.gz"])
    // the editor's new version: the old one goes once the last stage runs
    runStage(cache, names, 1, get("vscode-2.tar.gz"))
    runStage(cache, names, 2, "true")
    expect(downloads(cache)).toEqual(["vscode-2.tar.gz"])
    // a stage the image no longer has takes its downloads with it
    runStage(cache, ["system", "tidy"], 1, "true")
    expect(downloads(cache)).toEqual([])
    expect(fs.readdirSync(path.join(cache, "used")).sort()).toEqual(["system", "tidy"])
  } finally {
    fs.rmSync(cache, { recursive: true, force: true })
  }
})

it("leaves the cache as it was when a stage fails, and the stage's script ends where it failed", () => {
  const cache = cacheWith("vscode.tar.gz")
  try {
    expect(() => runStage(cache, ["system", "tidy"], 1, "false\necho never")).toThrow("stage tidy")
    expect(downloads(cache)).toEqual(["vscode.tar.gz"])
  } finally {
    fs.rmSync(cache, { recursive: true, force: true })
  }
})
