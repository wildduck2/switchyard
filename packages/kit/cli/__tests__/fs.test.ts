import { afterEach, describe, expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { readProfiles } from "../fs"

let tmp = ""
afterEach(() => {
  if (tmp) fs.rmSync(tmp, { recursive: true, force: true })
  tmp = ""
})

/** a repo holding these profile.yaml files, by folder */
function repo(profiles: Record<string, string>) {
  tmp = fs.mkdtempSync(path.join(os.tmpdir(), "sy-profiles-"))
  for (const [folder, yaml] of Object.entries(profiles)) {
    fs.mkdirSync(path.join(tmp, "sandboxes", folder), { recursive: true })
    fs.writeFileSync(path.join(tmp, "sandboxes", folder, "profile.yaml"), yaml)
  }
  return tmp
}

const head = (name: string) => `name: ${name}\ntitle: ${name}\ndescription: ${name}.\nprepare: "true"\n`
const BASE = (name: string) =>
  `${head(name)}base: ubuntu:26.04\nentrypoint: [sleep, infinity]\nshell: [bash]\nnodes: { default: 1, max: 3 }\nready: { run: "true" }\nreset: "true"\n`
const LAYER = (name: string, parent: string) => `${head(name)}extends: ${parent}\n`

describe("readProfiles", () => {
  it("parses a profile after the one it extends, whatever order their folders are in", () => {
    const got = readProfiles(repo({ alayer: LAYER("alayer", "zbase"), zbase: BASE("zbase") }))
    expect([...got.keys()]).toEqual(["alayer", "zbase"])
    expect(got.get("alayer")).toMatchObject({ extends: "zbase", nodes: { default: 1, max: 3 }, shell: ["bash"] })
  })
  it("refuses a chain that loops", () => {
    expect(() => readProfiles(repo({ a: LAYER("a", "b"), b: LAYER("b", "a") }))).toThrow('sandboxes/a/profile.yaml: "extends" makes a loop: a → b → a')
  })
  it("refuses a parent that is not in sandboxes/", () => {
    expect(() => readProfiles(repo({ a: LAYER("a", "nope") }))).toThrow('sandboxes/a/profile.yaml: "extends: nope" names no profile in sandboxes/')
  })
  it("still wants a profile's name to match its folder", () => {
    expect(() => readProfiles(repo({ a: BASE("b") }))).toThrow('sandboxes/a/profile.yaml: name "b" must match its folder "a"')
  })
})
