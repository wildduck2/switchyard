import { afterEach, expect, it } from "bun:test"

import { imageTag, type LoadedProfile } from "../profiles"
import { snapshotOf, snapshotTag } from "../snapshots"
import { addonRepo, cleanRepos, LINUX, linuxOf } from "./addon-repo"

afterEach(cleanRepos)

const tags = (lp: LoadedProfile, names: string[]) => snapshotOf(lp, names).map((l) => l.tag)

it("gives the profile alone no levels, and its own image", () => {
  const lp = linuxOf(addonRepo())
  expect(snapshotOf(lp, [])).toEqual([])
  expect(snapshotTag(lp, [])).toBe(imageTag(lp))
})

it("puts a level per add-on on the one below, in name order, whatever order they are asked in", () => {
  const lp = linuxOf(addonRepo())
  const levels = snapshotOf(lp, ["rust", "docker"])
  expect(levels.map((l) => [l.addon.addon.name, l.names])).toEqual([
    ["docker", ["docker"]],
    ["rust", ["docker", "rust"]],
  ])
  expect(levels.map((l) => l.from)).toEqual([imageTag(lp), levels[0].tag])
  for (const l of levels) expect(l.tag).toMatch(/^switchyard-sandbox-linux:[0-9a-f]{12}$/)
  expect(snapshotTag(lp, ["rust", "docker"])).toBe(levels[1].tag)
})

it("gives Rust alone a level of its own, apart from Rust on Docker", () => {
  const lp = linuxOf(addonRepo())
  expect(tags(lp, ["rust"])).not.toEqual(tags(lp, ["docker", "rust"]).slice(1))
})

it("changes a level's tag, and the tags above it, with its add-on's hash, and every tag with the profile's", () => {
  const both = ["docker", "rust"]
  const now = tags(linuxOf(addonRepo()), both)
  const rust = tags(linuxOf(addonRepo({ conf: { rust: "rust 2" } })), both)
  const docker = tags(linuxOf(addonRepo({ conf: { docker: "docker 2" } })), both)
  const base = tags(linuxOf(addonRepo({ linux: LINUX.replace("echo linux", "echo linux 2") })), both)
  expect([rust[0] === now[0], rust[1] === now[1]]).toEqual([true, false])
  expect([docker[0] === now[0], docker[1] === now[1]]).toEqual([false, false])
  expect([base[0] === now[0], base[1] === now[1]]).toEqual([false, false])
})
