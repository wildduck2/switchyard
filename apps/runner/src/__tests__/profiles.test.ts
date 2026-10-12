import { afterEach, expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { findProfileRoot, findRoot } from "@switchyard/kit/fs"
import { imageTag, type LoadedProfile, loadProfiles, profileHash } from "../profiles"

it("hashes the recipe and the files", () => {
  const d = loadProfiles(findRoot(import.meta.dir)).get("docker")
  if (!d) throw new Error("the docker profile is missing")
  expect(d.hash).toMatch(/^[0-9a-f]{12}$/)
  expect(d.files.find((f) => f.name === "usr/local/bin/sandbox-dockerd")?.mode).toBe(0o755)
  expect(d.files.find((f) => f.name === "etc/profile.d/switchyard.sh")?.mode).toBe(0o644)
  expect(profileHash(d.profile, d.files, d.from)).toBe(d.hash)
  const changed = [...d.files.slice(1), { ...d.files[0], content: new TextEncoder().encode("x") }]
  expect(profileHash(d.profile, changed, d.from)).not.toBe(d.hash)
  expect(profileHash({ ...d.profile, prepare: "echo" }, d.files, d.from)).not.toBe(d.hash)
  expect(
    profileHash(
      d.profile,
      d.files.map((f, i) => (i === 0 ? { ...f, mode: 0o600 } : f)),
      d.from,
    ),
  ).not.toBe(d.hash)
})

it("loads the rust profile, with its editor and the grading helpers", () => {
  const r = loadProfiles(findRoot(import.meta.dir)).get("rust")
  if (!r) throw new Error("the rust profile is missing")
  expect(r.profile.editor).toEqual(["nvim"])
  expect(r.profile.workdir).toBe("/root/lab")
  for (const b of ["sy-test", "sy-build", "sy-lint", "sy-run"]) expect(r.files.find((f) => f.name === `usr/local/bin/${b}`)?.mode).toBe(0o755)
  expect(r.files.some((f) => f.name === "root/.config/nvim/init.lua")).toBe(true)
})

it("run from source, reads the checkout's profiles, never a copy a build left in the package", () => {
  // what src/index.ts resolves; the bundle in dist/ finds the copy build.ts puts beside it
  expect(findProfileRoot(path.join(import.meta.dir, ".."))).toBe(findRoot(import.meta.dir))
})

let tmp = ""
afterEach(() => {
  if (tmp) fs.rmSync(tmp, { recursive: true, force: true })
  tmp = ""
})

/** write these profile.yaml files into a repo of their own and load it as the runner does */
function load(profiles: Record<string, string>) {
  tmp ||= fs.mkdtempSync(path.join(os.tmpdir(), "sy-chain-"))
  for (const [name, yaml] of Object.entries(profiles)) {
    fs.mkdirSync(path.join(tmp, "sandboxes", name), { recursive: true })
    fs.writeFileSync(path.join(tmp, "sandboxes", name, "profile.yaml"), yaml)
  }
  return loadProfiles(tmp)
}

const get = (m: Map<string, LoadedProfile>, name: string) => {
  const lp = m.get(name)
  if (!lp) throw new Error(`the ${name} profile is missing`)
  return lp
}

const BASE = `name: linux\ntitle: Linux\ndescription: The machine.\nbase: ubuntu:26.04\nprepare: echo one\nentrypoint: [sleep, infinity]\nshell: [bash]\nready: { run: "true" }\nreset: "true"\n`
const LAYER = `name: rust\ntitle: Rust\ndescription: Rust.\nextends: linux\nprepare: echo rust\n`

it("builds a layer on its base's image, so a change to the base changes the layer's tag", () => {
  const a = load({ linux: BASE, rust: LAYER })
  const base = get(a, "linux")
  const layer = get(a, "rust")
  expect(base.from).toBe("ubuntu:26.04")
  expect(layer.from).toBe(imageTag(base))
  expect(layer.parent).toBe(base)
  const b = load({ linux: BASE.replace("echo one", "echo two") })
  expect(get(b, "linux").hash).not.toBe(base.hash)
  expect(get(b, "rust").hash).not.toBe(layer.hash)
  expect(imageTag(layer)).toBe(`switchyard-sandbox-rust:${layer.hash}`)
})

it("hashes the volumes a profile keeps, and leaves a profile without any as it was", () => {
  const d = get(loadProfiles(findRoot(import.meta.dir)), "docker")
  expect(profileHash({ ...d.profile, volumes: ["/var/lib/docker"] }, d.files, d.from)).not.toBe(d.hash)
  expect(profileHash({ ...d.profile, volumes: [] }, d.files, d.from)).toBe(d.hash)
})
