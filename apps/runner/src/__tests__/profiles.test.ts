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

it("loads the rust profile, with the grading helpers", () => {
  const r = loadProfiles(findRoot(import.meta.dir)).get("rust")
  if (!r) throw new Error("the rust profile is missing")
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

it("loads the linux base: Ubuntu by its digest, privileged with its own Docker on a volume, VS Code in node 1", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const p = l.profile
  expect(l.from).toBe("ubuntu:26.04@sha256:f144425ff09be612d6d9ad965196e9cdc23dae1f42110a8a11a3e9a8198759f7")
  expect(l.parent).toBeUndefined()
  expect(p.entrypoint).toEqual(["/usr/local/bin/sandbox-dockerd", "supervise"])
  expect(p.privileged).toBe(true)
  expect(p.shell).toEqual(["bash", "-l"])
  expect(p.workdir).toBe("/root/lab")
  expect(p.volumes).toEqual(["/var/lib/docker"])
  expect(p.mirror).toBe(true)
  expect(p.editor).toEqual({ port: 8090 })
  expect(p.nodes).toEqual({ default: 1, max: 3 })
  expect(p.resources).toEqual({ memory: 2048, cpus: 2 })
  expect(p.ports).toEqual(Array.from({ length: 10 }, (_, i) => 8080 + i))
  expect(p.ready.run).toStartWith("sandbox-ready && ")
  expect(p.reset).toBe("sandbox-reset")
  expect(p.stop).toBeUndefined()
})

it("ships the linux base's commands executable, and its settings as JSON", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const file = (name: string) => l.files.find((f) => f.name === name)
  for (const name of [
    "usr/local/bin/sandbox-dockerd",
    "usr/local/bin/sandbox-editor",
    "usr/local/bin/sandbox-ready",
    "usr/local/bin/sandbox-reset",
    "usr/local/lib/sandbox/get",
    "usr/local/lib/sandbox/vsix",
  ])
    expect(`${name} ${file(name)?.mode.toString(8)}`).toBe(`${name} 755`)
  for (const name of ["usr/local/lib/sandbox/sandbox-editor.cjs", "etc/profile.d/switchyard.sh", "etc/switchyard/motd", "root/.bashrc"])
    expect(`${name} ${file(name)?.mode.toString(8)}`).toBe(`${name} 644`)
  const json = (name: string) => JSON.parse(new TextDecoder().decode(file(name)?.content ?? new Uint8Array()))
  expect(json("etc/docker/daemon.default.json")).toEqual({ hosts: ["unix:///var/run/docker.sock"], "registry-mirrors": ["http://mirror:5000"] })
  expect(json("root/.openvscode-server/data/Machine/settings.json")).toMatchObject({
    "workbench.startupEditor": "none",
    "editor.formatOnSave": true,
    "terminal.integrated.defaultProfile.linux": "bash",
    "remote.autoForwardPorts": false,
  })
})

it("writes the linux base's scripts and its prepare as plain sh, which is dash in the image", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  /** `sh -n`: the exit status and what it said, or "0" for a script that parses */
  const syntax = (args: string[]) => {
    const r = Bun.spawnSync(["sh", "-n", ...args], { stdout: "pipe", stderr: "pipe" })
    return `${r.exitCode} ${r.stderr.toString().trim()}`.trim()
  }
  const scripts = l.files.filter((f) => f.mode === 0o755 || f.name.endsWith(".sh") || f.name === "root/.bashrc").map((f) => f.name)
  expect(scripts).toEqual([
    "etc/profile.d/switchyard.sh",
    "root/.bashrc",
    "usr/local/bin/sandbox-dockerd",
    "usr/local/bin/sandbox-editor",
    "usr/local/bin/sandbox-ready",
    "usr/local/bin/sandbox-reset",
    "usr/local/lib/sandbox/get",
    "usr/local/lib/sandbox/vsix",
  ])
  for (const name of scripts) expect(`${name}: ${syntax([path.join(l.dir, l.profile.files ?? "", name)])}`).toBe(`${name}: 0`)
  expect(syntax(["-c", `set -e\n${l.profile.prepare}`])).toBe("0")
})
