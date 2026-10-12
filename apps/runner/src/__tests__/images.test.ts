import { afterEach, expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import type { SandboxInfo } from "@switchyard/kit/protocol"

import { imageTag, type LoadedProfile, loadProfiles } from "../profiles"
import { Sandbox } from "../sandbox"
import { FakeDocker, readTar } from "./fake-docker"

const DIGEST = `sha256:${"f".repeat(64)}`
const LINUX = `name: linux
title: Linux
description: The machine.
base: ubuntu:26.04@${DIGEST}
prepare: echo linux
entrypoint: [sleep, infinity]
shell: [bash]
volumes: [/var/lib/docker]
nodes: { default: 1, max: 3 }
ready: { run: "true" }
reset: "true"
`
const RUST = `name: rust
title: Rust
description: Rust on the machine.
extends: linux
prepare: echo rust
`
const DOCKER = `name: docker
title: Docker
description: Docker on the machine.
extends: linux
prepare: echo docker
`

let tmp = ""
afterEach(() => {
  if (tmp) fs.rmSync(tmp, { recursive: true, force: true })
  tmp = ""
})

/** write these profiles into a repo of their own (over what is there) and load it as the runner does */
function load(profiles: Record<string, string>) {
  tmp ||= fs.mkdtempSync(path.join(os.tmpdir(), "sy-images-"))
  for (const [name, yaml] of Object.entries(profiles)) {
    fs.mkdirSync(path.join(tmp, "sandboxes", name), { recursive: true })
    fs.writeFileSync(path.join(tmp, "sandboxes", name, "profile.yaml"), yaml)
  }
  return loadProfiles(tmp)
}

function setup(profiles = load({ linux: LINUX, rust: RUST }), docker = new FakeDocker()) {
  const logs: string[] = []
  const sandbox = new Sandbox(docker, profiles, {}, (l) => logs.push(l))
  return { docker, logs, sandbox, profiles }
}

const tag = (profiles: Map<string, LoadedProfile>, name: string) => {
  const lp = profiles.get(name)
  if (!lp) throw new Error(`the ${name} profile is missing`)
  return imageTag(lp)
}
const builds = (d: FakeDocker) => d.events.filter((e) => /^(pull|build|commit) /.test(e))
const removed = (d: FakeDocker) => d.events.filter((e) => e.startsWith("rmi "))

it("pulls the base image by its digest, then builds the base's image and the layer's on it", async () => {
  const { docker, sandbox, profiles } = setup()
  await sandbox.ensure({ profile: "rust", nodes: 1 })
  const linux = tag(profiles, "linux")
  const rust = tag(profiles, "rust")
  expect(builds(docker)).toEqual([`pull ubuntu@${DIGEST}`, `build ubuntu@${DIGEST}`, `commit ${linux}`, `build ${linux}`, `commit ${rust}`])
  expect(sandbox.info.phase).toBe("ready")
})

it("commits each image with its profile's label and the volumes it keeps", async () => {
  const { docker, sandbox, profiles } = setup()
  await sandbox.ensure({ profile: "rust", nodes: 1 })
  const img = docker.find(tag(profiles, "rust"))
  expect(img?.Config.Volumes).toEqual({ "/var/lib/docker": {} })
  expect(img?.Config.Labels).toEqual({ "dev.switchyard": "image", "dev.switchyard.profile": "rust" })
})

it("after the layer's build fails, starting again builds only the layer", async () => {
  const { docker, sandbox, profiles } = setup()
  const linux = tag(profiles, "linux")
  docker.exitFor = (image) => (image === linux ? 1 : 0)
  await expect(sandbox.ensure({ profile: "rust", nodes: 1 })).rejects.toThrow(/Preparing the Rust image failed \(exit 1\)/)
  expect(sandbox.info.phase).toBe("error")
  docker.exitFor = () => 0
  docker.events = []
  await sandbox.ensure({ profile: "rust", nodes: 1 })
  expect(builds(docker)).toEqual([`build ${linux}`, `commit ${tag(profiles, "rust")}`])
})

it("rebuilds the layer when its base changes, and removes the old images, the layer's first", async () => {
  const first = setup()
  await first.sandbox.ensure({ profile: "rust", nodes: 1 })
  await first.sandbox.destroy()
  const old = { linux: tag(first.profiles, "linux"), rust: tag(first.profiles, "rust") }
  const next = setup(load({ linux: LINUX.replace("echo linux", "echo linux 2") }), first.docker)
  first.docker.events = []
  await next.sandbox.ensure({ profile: "rust", nodes: 1 })
  const linux = tag(next.profiles, "linux")
  expect(builds(first.docker)).toEqual([`build ubuntu@${DIGEST}`, `commit ${linux}`, `build ${linux}`, `commit ${tag(next.profiles, "rust")}`])
  expect(removed(first.docker)).toEqual([`rmi ${old.rust}`, `rmi ${old.linux}`])
})

it("keeps an old base while another layer's image is built on it, and removes it once that layer is built again", async () => {
  const a = setup(load({ linux: LINUX, rust: RUST, docker: DOCKER }))
  await a.sandbox.ensure({ profile: "rust", nodes: 1 })
  await a.sandbox.ensure({ profile: "docker", nodes: 1 }, true)
  await a.sandbox.destroy()
  const old = { linux: tag(a.profiles, "linux"), docker: tag(a.profiles, "docker") }
  const b = setup(load({ linux: LINUX.replace("echo linux", "echo linux 2") }), a.docker)
  await b.sandbox.ensure({ profile: "rust", nodes: 1 })
  // the old Docker image is built on the old base, so the engine refuses to remove the base
  expect(a.docker.find(old.linux)).toBeDefined()
  await b.sandbox.ensure({ profile: "docker", nodes: 1 }, true)
  expect(a.docker.find(old.docker)).toBeUndefined()
  expect(a.docker.find(old.linux)).toBeUndefined()
  await b.sandbox.destroy()
})

it("removes the image an older profile left, such as the Debian Rust image", async () => {
  const { docker, sandbox } = setup()
  docker.addImage("switchyard-sandbox-rust:576b6f8c8afa", { "dev.switchyard": "image", "dev.switchyard.profile": "rust" })
  await sandbox.ensure({ profile: "rust", nodes: 1 })
  expect(removed(docker)).toContain("rmi switchyard-sandbox-rust:576b6f8c8afa")
})

it("pulls and builds nothing when every image is there", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "rust", nodes: 1 })
  await sandbox.destroy()
  docker.events = []
  await sandbox.ensure({ profile: "rust", nodes: 1 })
  expect(builds(docker)).toEqual([])
})

it("gives node 1 the editor's port on 127.0.0.1 and a new token, in a file only root reads", async () => {
  const { docker, logs, sandbox } = setup(load({ linux: `${LINUX}editor: { port: 8090 }\n`, rust: RUST }))
  await sandbox.ensure({ profile: "linux", nodes: 2 })
  const editor = sandbox.info.editor
  if (!editor) throw new Error("the sandbox has no editor")
  expect(editor.token).toMatch(/^[A-Za-z0-9_-]{32}$/)
  const node1 = docker.byName("switchyard-linux-1")
  const node2 = docker.byName("switchyard-linux-2")
  if (!node1 || !node2) throw new Error("the sandbox has no second node")
  expect(node1.archives.flatMap((a) => readTar(a))).toEqual([{ name: "etc/switchyard/editor-token", mode: 0o600, content: editor.token }])
  expect((node1.body.HostConfig as { PortBindings: object }).PortBindings).toEqual({ "8090/tcp": [{ HostIp: "127.0.0.1", HostPort: String(editor.port) }] })
  // never in the environment, the container's settings or the log
  expect(JSON.stringify(node1.body)).not.toContain(editor.token)
  expect(logs.join("\n")).not.toContain(editor.token)
  expect(node2.archives).toEqual([])
  expect((node2.body.HostConfig as { PortBindings: object }).PortBindings).toEqual({})
  // a recreated sandbox refuses the old address
  await sandbox.reset("hard")
  expect(sandbox.info.editor?.token).toMatch(/^[A-Za-z0-9_-]{32}$/)
  expect(sandbox.info.editor?.token).not.toBe(editor.token)
  await sandbox.destroy()
})

/** every state the sandbox published while `run` ran */
async function watch(sandbox: Sandbox, run: () => Promise<unknown>) {
  const seen: SandboxInfo[] = []
  const on = (i: SandboxInfo) => seen.push(i)
  sandbox.on("info", on)
  try {
    await run()
  } finally {
    sandbox.off("info", on)
  }
  return seen
}
const stages = (i: SandboxInfo | undefined) => i?.setup?.map((s) => `${s.id} | ${s.label} | ${s.state}`)

it("reports a first start as stages with their times, and never says stopped on the way", async () => {
  const { sandbox } = setup()
  const seen = await watch(sandbox, () => sandbox.ensure({ profile: "rust", nodes: 1 }))
  const last = seen.at(-1)
  expect(last?.phase).toBe("ready")
  expect(stages(last)).toEqual([
    "pull | Download ubuntu:26.04 | done",
    "build:linux | Build the Linux image | done",
    "build:rust | Build the Rust image | done",
    "node:1 | Start node 1 | done",
  ])
  for (const s of last?.setup ?? []) expect(s.endedAt).toBeGreaterThanOrEqual(s.startedAt ?? Number.NaN)
  // each stage was the active one, in turn, and said so as the sandbox's message
  const active = seen.flatMap((i) => i.setup?.filter((s) => s.state === "active").map((s) => s.label) ?? [])
  expect([...new Set(active)]).toEqual(["Download ubuntu:26.04", "Build the Linux image", "Build the Rust image", "Start node 1"])
  expect([...new Set(seen.slice(0, -1).map((i) => i.message))]).toEqual([
    "Download ubuntu:26.04",
    "Build the Linux image",
    "Build the Rust image",
    "Start node 1",
  ])
  expect([...new Set(seen.slice(0, -1).map((i) => i.phase))]).toEqual(["building", "starting"])
})

it("lists only the stages a start needs", async () => {
  const { sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.destroy()
  expect(sandbox.info.setup).toBeUndefined()
  await sandbox.ensure({ profile: "rust", nodes: 1 })
  expect(stages(sandbox.info)).toEqual(["build:rust | Build the Rust image | done", "node:1 | Start node 1 | done"])
})

it("marks the stage that failed, and leaves the ones after it waiting", async () => {
  const { docker, sandbox, profiles } = setup()
  const linux = tag(profiles, "linux")
  docker.exitFor = (image) => (image === linux ? 1 : 0)
  await expect(sandbox.ensure({ profile: "rust", nodes: 1 })).rejects.toThrow(/Preparing the Rust image failed/)
  expect(sandbox.info.phase).toBe("error")
  expect(stages(sandbox.info)).toEqual([
    "pull | Download ubuntu:26.04 | done",
    "build:linux | Build the Linux image | done",
    "build:rust | Build the Rust image | failed",
    "node:1 | Start node 1 | waiting",
  ])
})

it("lists only the new nodes when a running sandbox grows", async () => {
  const { sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.ensure({ profile: "linux", nodes: 3 })
  expect(stages(sandbox.info)).toEqual(["node:2 | Start node 2 | done", "node:3 | Start node 3 | done"])
  await sandbox.destroy()
})

it("goes from resetting straight to a recreate's stages, never through stopped", async () => {
  const { sandbox } = setup()
  await sandbox.ensure({ profile: "rust", nodes: 1 })
  const seen = await watch(sandbox, () => sandbox.reset("hard"))
  expect(seen.map((i) => i.phase)).not.toContain("stopped")
  expect(seen[0]?.phase).toBe("resetting")
  expect(stages(seen.at(-1))).toEqual(["node:1 | Start node 1 | done"])
  await sandbox.destroy()
})

it("tells whoever listens for log every line it prints, the prepare's output among them, so a page can show the build", async () => {
  const { logs, sandbox } = setup()
  const heard: string[] = []
  sandbox.on("log", (l: string) => heard.push(l))
  await sandbox.ensure({ profile: "rust", nodes: 1 })
  expect(heard).toEqual(logs)
  expect(heard).toContain("Preparing the Linux sandbox image")
  // what FakeDocker's prepare prints
  expect(heard).toContain("step")
})
