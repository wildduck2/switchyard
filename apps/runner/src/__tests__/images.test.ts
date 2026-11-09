import { afterEach, expect, it } from "bun:test"
import net from "node:net"

import type { SandboxInfo } from "@switchyard/kit/protocol"

import { freePort } from "../editor"
import { imageTag, type LoadedProfile } from "../profiles"
import { Sandbox, type SandboxError } from "../sandbox"
import { memoryStore, type Wanted } from "../settings"
import { snapshotOf } from "../snapshots"
import { stagesOf } from "../stages"
import { addonRepo, cleanRepos, DIGEST, LINUX, linuxOf, STAGED, stagedRepo } from "./addon-repo"
import { FakeDocker, readTar } from "./fake-docker"

afterEach(cleanRepos)

/** the Docker course's machine: a profile with no add-ons */
const DOCKER = `name: docker
title: Docker Engine
description: The Docker course's machine.
base: docker:dind
prepare: echo docker
entrypoint: [sleep, infinity]
shell: [bash]
ready: { run: echo docker }
reset: "true"
`

function setup(wanted: Wanted = {}, profiles = addonRepo(), docker = new FakeDocker()) {
  const logs: string[] = []
  const sandbox = new Sandbox(docker, profiles, {}, (l) => logs.push(l), memoryStore(wanted))
  return { docker, logs, sandbox, profiles }
}

/** the linux profile's image, then the level of each of these add-ons, in name order */
function tags(profiles: Map<string, LoadedProfile>, names: string[]) {
  const lp = linuxOf(profiles)
  return [imageTag(lp), ...snapshotOf(lp, names).map((l) => l.tag)]
}
const builds = (d: FakeDocker) => d.events.filter((e) => /^(pull|build|commit) /.test(e))
const removed = (d: FakeDocker) => d.events.filter((e) => e.startsWith("rmi "))
const imageOf = (d: FakeDocker, n: number) => d.byName(`switchyard-linux-${n}`)?.Image
/** the error a promise fails with, or null */
const failure = (p: Promise<unknown>) =>
  p.then(
    () => null,
    (e: unknown) => e as SandboxError,
  )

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

it("pulls the base image by its digest, then builds the profile's image", async () => {
  const { docker, sandbox, profiles } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(builds(docker)).toEqual([`pull ubuntu@${DIGEST}`, `build ubuntu@${DIGEST}`, `commit ${tags(profiles, [])[0]}`])
  expect(sandbox.info.phase).toBe("ready")
})

it("commits the profile's image with its entrypoint, its volumes and labels that name no add-ons", async () => {
  const { docker, sandbox, profiles } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  const img = docker.find(tags(profiles, [])[0])
  expect(img?.Config.Entrypoint).toEqual(["sleep", "infinity"])
  expect(img?.Config.Volumes).toEqual({ "/var/lib/docker": {} })
  expect(img?.Config.Labels).toEqual({ "dev.switchyard": "image", "dev.switchyard.profile": "linux", "dev.switchyard.addons": "" })
})

it("builds a level for each add-on that is on, in name order, each on the one below, and starts the nodes on the top one", async () => {
  const { docker, sandbox, profiles } = setup({ linux: ["rust", "docker"] })
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  const [base, withDocker, withBoth] = tags(profiles, ["docker", "rust"])
  expect(builds(docker)).toEqual([
    `pull ubuntu@${DIGEST}`,
    `build ubuntu@${DIGEST}`,
    `commit ${base}`,
    `build ${base}`,
    `commit ${withDocker}`,
    `build ${withDocker}`,
    `commit ${withBoth}`,
  ])
  expect(imageOf(docker, 1)).toBe(withBoth)
})

it("builds a level from the add-on's files and install, with its cache and environment, and commits none of the build's settings", async () => {
  const { docker, sandbox, profiles } = setup({ linux: ["docker", "rust"] })
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  const [base, withDocker, withBoth] = tags(profiles, ["docker", "rust"])
  const builder = docker.history.find((c) => c.Labels["dev.switchyard"] === "builder" && c.Image === base)
  if (!builder) throw new Error("the Docker level was not built")
  expect(builder.body.Entrypoint).toEqual(["sh", "-ec"])
  expect((builder.body.Cmd as string[])[0]).toContain("echo install-docker")
  expect(builder.body.Env).toContain("SANDBOX_CACHE=/var/cache/switchyard/docker")
  expect((builder.body.HostConfig as { Mounts: object[] }).Mounts).toEqual([{ Type: "volume", Source: "switchyard-addons", Target: "/var/cache/switchyard" }])
  expect(builder.archives.flatMap((a) => readTar(a)).map((f) => f.name)).toEqual(["etc/docker.conf"])
  // what a node runs: the profile's entrypoint, environment and volumes, none of the build's
  const img = docker.find(withDocker)
  expect(img?.Config.Entrypoint).toEqual(["sleep", "infinity"])
  expect(img?.Config.Env).toEqual(["PATH=/usr/bin:/bin"])
  expect(img?.Config.Volumes).toEqual({ "/var/lib/docker": {} })
  expect(img?.Config.Labels).toEqual({ "dev.switchyard": "image", "dev.switchyard.profile": "linux", "dev.switchyard.addons": "docker" })
  expect(docker.find(withBoth)?.Config.Labels["dev.switchyard.addons"]).toBe("docker,rust")
  // the build containers go, with their anonymous volumes
  expect([...docker.containers.values()].filter((c) => c.Labels["dev.switchyard"] === "builder")).toEqual([])
})

it("starts from a snapshot that is there without building or installing, once its add-ons' ready checks pass", async () => {
  const { docker, sandbox } = setup({ linux: ["docker"] })
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.destroy()
  docker.events = []
  docker.execs.length = 0
  const info = await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(builds(docker)).toEqual([])
  const cmds = docker.execs.map((e) => e.Cmd.join(" "))
  expect(cmds.some((c) => c.includes("echo ready-docker"))).toBe(true)
  expect(cmds.some((c) => c.includes("echo install-docker"))).toBe(false)
  expect(info.addons).toEqual([{ name: "docker", state: "ready", version: "1.0" }])
})

it("builds only the levels above the highest one that is there", async () => {
  const { docker, sandbox, profiles } = setup({ linux: ["docker"] })
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.setAddons("linux", ["docker", "rust"])
  await sandbox.destroy()
  docker.events = []
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  const [, withDocker, withBoth] = tags(profiles, ["docker", "rust"])
  expect(builds(docker)).toEqual([`build ${withDocker}`, `commit ${withBoth}`])
})

it("recreates a sandbox from the snapshot of the last lesson's add-ons, and no others", async () => {
  const { docker, sandbox, profiles } = setup({ linux: ["docker"] })
  await sandbox.ensure({ profile: "linux", nodes: 1, addons: ["rust"] })
  expect(sandbox.wanted()).toEqual({ linux: ["docker", "rust"] })
  docker.events = []
  await sandbox.reset("hard")
  const [base, withRust] = tags(profiles, ["rust"])
  expect(builds(docker)).toEqual([`build ${base}`, `commit ${withRust}`])
  expect(imageOf(docker, 1)).toBe(withRust)
  expect(sandbox.wanted()).toEqual({ linux: ["rust"] })
  expect(sandbox.info.addons).toEqual([{ name: "rust", state: "ready", version: "1.0" }])
})

it("recreates a sandbox asked for without add-ons as Linux alone", async () => {
  const { docker, sandbox, profiles } = setup({ linux: ["rust"] })
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(imageOf(docker, 1)).toBe(tags(profiles, ["rust"])[1])
  await sandbox.reset("hard")
  expect(imageOf(docker, 1)).toBe(tags(profiles, [])[0])
  expect(sandbox.wanted()).toEqual({})
  expect(sandbox.info.addons).toEqual([])
})

it("a level whose commit the engine refuses fails the start and drops the add-on", async () => {
  const { docker, sandbox, profiles } = setup({ linux: ["docker", "rust"] })
  const [, withDocker, withBoth] = tags(profiles, ["docker", "rust"])
  docker.failCommit = (ref) => (ref === withBoth ? "write /var/lib/docker/overlay2: no space left on device" : null)
  const err = await failure(sandbox.ensure({ profile: "linux", nodes: 1 }))
  const why = "Adding Rust to the Linux image failed: write /var/lib/docker/overlay2: no space left on device"
  expect(err?.code).toBe("addon-failed")
  expect(err?.message).toBe(why)
  expect(sandbox.info.phase).toBe("error")
  expect(sandbox.wanted()).toEqual({ linux: ["docker"] })
  expect(sandbox.info.addons).toEqual([
    { name: "docker", state: "waiting" },
    { name: "rust", state: "failed", error: why },
  ])
  // Try again: the machine starts without it, on the level that was built
  docker.failCommit = () => null
  docker.events = []
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(builds(docker)).toEqual([])
  expect(imageOf(docker, 1)).toBe(withDocker)
})

it("a level whose install fails names the add-on, marks its stage and drops it", async () => {
  const { docker, sandbox, profiles } = setup({ linux: ["docker"] })
  docker.exitFor = (image) => (image === tags(profiles, [])[0] ? 1 : 0)
  const err = await failure(sandbox.ensure({ profile: "linux", nodes: 1 }))
  expect(err?.code).toBe("addon-failed")
  expect(err?.message).toBe("Adding Docker to the Linux image failed (exit 1):\nE: failed")
  expect(stages(sandbox.info)).toEqual([
    "pull | Download ubuntu:26.04 | done",
    "build:linux | Build the Linux image | done",
    "addon:docker | Add Docker to the Linux image | failed",
    "node:1 | Start node 1 | waiting",
  ])
  expect(sandbox.wanted()).toEqual({})
})

it("a failed build of the profile's image keeps the add-ons wanted, and leaves the stages after it waiting", async () => {
  const { docker, sandbox } = setup({ linux: ["docker"] })
  docker.exitFor = (image) => (image === `ubuntu@${DIGEST}` ? 1 : 0)
  await expect(sandbox.ensure({ profile: "linux", nodes: 1 })).rejects.toThrow("Preparing the Linux image failed (exit 1):\nE: failed")
  expect(sandbox.info.phase).toBe("error")
  expect(stages(sandbox.info)).toEqual([
    "pull | Download ubuntu:26.04 | done",
    "build:linux | Build the Linux image | failed",
    "addon:docker | Add Docker to the Linux image | waiting",
    "node:1 | Start node 1 | waiting",
  ])
  expect(sandbox.wanted()).toEqual({ linux: ["docker"] })
})

it("fails a start whose snapshot has an add-on that never gets ready, and starts without it the next time", async () => {
  const { docker, sandbox, profiles } = setup({ linux: ["docker"] })
  docker.onExec = (e) => (e.Cmd.join(" ").includes("echo ready-docker") ? { out: "Cannot connect to the Docker daemon\n", code: 1 } : {})
  const err = await failure(sandbox.ensure({ profile: "linux", nodes: 1 }))
  expect(err?.code).toBe("addon-failed")
  expect(err?.message).toBe("Docker did not become ready within 1 s. Cannot connect to the Docker daemon")
  expect(sandbox.wanted()).toEqual({})
  docker.onExec = () => ({})
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(imageOf(docker, 1)).toBe(tags(profiles, [])[0])
})

it("takes an add-on turned off since the start off each node the sandbox grows by", async () => {
  const { docker, sandbox } = setup({ linux: ["docker"] })
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.setAddons("linux", [])
  docker.execs.length = 0
  await sandbox.ensure({ profile: "linux", nodes: 2 })
  const node2 = docker.execs.filter((e) => docker.containers.get(e.container)?.name === "switchyard-linux-2").map((e) => e.Cmd.join(" "))
  expect(node2.some((c) => c.includes("echo remove-docker"))).toBe(true)
  expect(sandbox.info.addons).toEqual([])
})

it("drops an add-on that never gets ready on a node the sandbox grows by, and takes it off the nodes that stay", async () => {
  const { docker, sandbox } = setup({ linux: ["docker"] })
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  docker.execs.length = 0
  docker.onExec = (e) =>
    e.Cmd.join(" ").includes("echo ready-docker") && docker.containers.get(e.container)?.name === "switchyard-linux-2"
      ? { out: "Cannot connect to the Docker daemon\n", code: 1 }
      : {}
  const err = await failure(sandbox.ensure({ profile: "linux", nodes: 2 }))
  expect(err?.code).toBe("addon-failed")
  expect(docker.byName("switchyard-linux-2")).toBeUndefined()
  const node1 = docker.execs.filter((e) => docker.containers.get(e.container)?.name === "switchyard-linux-1").map((e) => e.Cmd.join(" "))
  expect(node1.some((c) => c.includes("echo remove-docker"))).toBe(true)
  expect(sandbox.wanted()).toEqual({})
  expect(sandbox.info.phase).toBe("ready")
})

/** the tags of the staged linux profile's stages, its own image last */
const stageTags = (profiles: Map<string, LoadedProfile>) => stagesOf(linuxOf(profiles)).map((s) => s.tag)
const builders = (d: FakeDocker) => d.history.filter((c) => c.Labels["dev.switchyard"] === "builder")

it("builds a staged profile's image a stage at a time, each on the one below, its files copied in by the stage that names them", async () => {
  const { docker, sandbox, profiles } = setup({}, stagedRepo())
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  const [system, editor, image] = stageTags(profiles)
  expect(builds(docker)).toEqual([
    `pull ubuntu@${DIGEST}`,
    `build ubuntu@${DIGEST}`,
    `commit ${system}`,
    `build ${system}`,
    `commit ${editor}`,
    `build ${editor}`,
    `commit ${image}`,
  ])
  expect(imageOf(docker, 1)).toBe(image)
  expect(builders(docker).map((c) => c.archives.flatMap((a) => readTar(a)).map((f) => f.name))).toEqual([[], ["usr/local/lib/sandbox/get"], ["etc/motd"]])
  // each runs its own script, between the lines that keep its downloads in the cache
  expect(builders(docker).map((c) => (c.body.Cmd as string[])[0].split("\n").find((l) => l.startsWith("echo ")))).toEqual([
    "echo system",
    "echo editor",
    "echo tidy",
  ])
  for (const c of builders(docker)) expect(c.body.Env).toContain("SANDBOX_CACHE=/var/cache/switchyard/linux")
  // a stage is an image the next build starts from, never a node: no volumes, and no add-ons to name
  for (const t of [system, editor]) {
    expect(docker.find(t)?.Config.Labels).toEqual({ "dev.switchyard": "stage", "dev.switchyard.profile": "linux" })
    expect(docker.find(t)?.Config.Volumes).toEqual({})
  }
  expect(docker.find(image)?.Config.Labels).toEqual({ "dev.switchyard": "image", "dev.switchyard.profile": "linux", "dev.switchyard.addons": "" })
  expect(docker.find(image)?.Config.Volumes).toEqual({ "/var/lib/docker": {} })
})

it("rebuilds a staged image from the stage that changed, on the stage below it, and removes the stages no image has any more", async () => {
  const first = setup({}, stagedRepo())
  await first.sandbox.ensure({ profile: "linux", nodes: 1 })
  await first.sandbox.destroy()
  const old = stageTags(first.profiles)
  const next = setup({}, stagedRepo({ linux: STAGED.replace("run: echo editor", "run: echo editor again") }), first.docker)
  first.docker.events = []
  await next.sandbox.ensure({ profile: "linux", nodes: 1 })
  const [system, editor, image] = stageTags(next.profiles)
  expect(system).toBe(old[0])
  expect(builds(first.docker)).toEqual([`build ${system}`, `commit ${editor}`, `build ${editor}`, `commit ${image}`])
  expect(removed(first.docker)).toEqual([`rmi ${old[2]}`, `rmi ${old[1]}`])
  expect(first.docker.find(system)).toBeDefined()
})

it("fails a staged build in the stage that failed, naming it, and builds on the stages below it the next time", async () => {
  const profiles = stagedRepo()
  const [system, editor, image] = stageTags(profiles)
  const { docker, sandbox } = setup({}, profiles)
  docker.exitFor = (from) => (from === system ? 1 : 0)
  await expect(sandbox.ensure({ profile: "linux", nodes: 1 })).rejects.toThrow("Preparing the Linux image failed in its editor stage (exit 1):\nE: failed")
  docker.exitFor = () => 0
  docker.events = []
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(builds(docker)).toEqual([`build ${system}`, `commit ${editor}`, `build ${editor}`, `commit ${image}`])
})

it("rebuilds the profile's image and its levels when the profile changes, and removes the old ones, the top first", async () => {
  const first = setup({ linux: ["docker"] })
  await first.sandbox.ensure({ profile: "linux", nodes: 1 })
  await first.sandbox.destroy()
  const old = tags(first.profiles, ["docker"])
  const next = setup({ linux: ["docker"] }, addonRepo({ linux: LINUX.replace("echo linux", "echo linux 2") }), first.docker)
  first.docker.events = []
  await next.sandbox.ensure({ profile: "linux", nodes: 1 })
  const now = tags(next.profiles, ["docker"])
  expect(builds(first.docker)).toEqual([`build ubuntu@${DIGEST}`, `commit ${now[0]}`, `build ${now[0]}`, `commit ${now[1]}`])
  expect(removed(first.docker)).toEqual([`rmi ${old[1]}`, `rmi ${old[0]}`])
})

it("keeps each profile's image and the levels of the add-ons that are on, and removes every other sandbox image", async () => {
  const profiles = addonRepo({ others: { docker: DOCKER } })
  const { docker, sandbox } = setup({ linux: ["rust"] }, profiles)
  const course = profiles.get("docker")
  if (!course) throw new Error("the docker profile is missing")
  docker.addImage(imageTag(course), { "dev.switchyard": "image", "dev.switchyard.profile": "docker" })
  // the Debian Rust image, whose profile the repo no longer has, and a snapshot of a set that is not on
  docker.addImage("switchyard-sandbox-rust:576b6f8c8afa", { "dev.switchyard": "image", "dev.switchyard.profile": "rust" })
  docker.addImage("switchyard-sandbox-linux:0123456789ab", { "dev.switchyard": "image", "dev.switchyard.profile": "linux", "dev.switchyard.addons": "docker" })
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(removed(docker).sort()).toEqual(["rmi switchyard-sandbox-linux:0123456789ab", "rmi switchyard-sandbox-rust:576b6f8c8afa"])
  for (const t of [imageTag(course), ...tags(profiles, ["rust"])]) expect(docker.find(t)).toBeDefined()
})

it("sweeps when the runner starts, and not when an add-on is turned on or off", async () => {
  const { docker, sandbox, profiles } = setup({ linux: ["docker"] })
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.setAddons("linux", ["rust"])
  expect(removed(docker)).toEqual([])
  await sandbox.destroy()
  const [base, withDocker] = tags(profiles, ["docker"])
  await setup({ linux: ["rust"] }, profiles, docker).sandbox.removeStale()
  expect(removed(docker)).toEqual([`rmi ${withDocker}`])
  expect(docker.find(base)).toBeDefined()
})

it("sweeps the add-ons' cache in node 1 after a start, keeping the folder of every add-on the repo has", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 2 })
  const sweeps = docker.execs.filter((e) => e.Cmd.includes("/var/cache/switchyard"))
  expect(sweeps.map((e) => docker.containers.get(e.container)?.name)).toEqual(["switchyard-linux-1"])
  expect(sweeps[0]?.Cmd.slice(-3)).toEqual(["/var/cache/switchyard", "docker", "rust"])
})

it("publishes node 1's ports on the runner's address, and keeps the editor's on 127.0.0.1, which the runner reaches it on", async () => {
  const port = await freePort()
  const docker = new FakeDocker()
  const sandbox = new Sandbox(docker, addonRepo({ linux: `${LINUX}editor: { port: 8090 }\n` }), { ports: [port], host: "0.0.0.0" }, () => {}, memoryStore({}))
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  const editor = sandbox.info.editor
  const node1 = docker.byName("switchyard-linux-1")
  if (!editor || !node1) throw new Error("the sandbox has no editor")
  expect((node1.body.HostConfig as { PortBindings: object }).PortBindings).toEqual({
    [`${port}/tcp`]: [{ HostIp: "0.0.0.0", HostPort: String(port) }],
    "8090/tcp": [{ HostIp: "127.0.0.1", HostPort: String(editor.port) }],
  })
  expect(sandbox.info.ports).toEqual([port])
  await sandbox.destroy()
})

it("leaves out a port that is busy on this machine's loopback, even when it publishes on every network", async () => {
  const port = await freePort()
  const busy = net.createServer().listen(port, "127.0.0.1")
  await new Promise((r) => busy.once("listening", r))
  try {
    const docker = new FakeDocker()
    const logs: string[] = []
    const sandbox = new Sandbox(docker, addonRepo(), { ports: [port], host: "0.0.0.0" }, (l) => logs.push(l), memoryStore({}))
    await sandbox.ensure({ profile: "linux", nodes: 1 })
    expect(sandbox.info.ports).toEqual([])
    expect(logs).toContain(`Port ${port} is busy on this machine; it will not be published from the sandbox`)
    await sandbox.destroy()
  } finally {
    busy.close()
  }
})

it("gives node 1 the editor's port on 127.0.0.1 and a new token, in a file only root reads", async () => {
  const { docker, logs, sandbox } = setup({}, addonRepo({ linux: `${LINUX}editor: { port: 8090 }\n` }))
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

it("reports a first start as stages with their times, a level per add-on among them, and never says stopped on the way", async () => {
  const { sandbox } = setup({ linux: ["docker", "rust"] })
  const seen = await watch(sandbox, () => sandbox.ensure({ profile: "linux", nodes: 1 }))
  const last = seen.at(-1)
  expect(last?.phase).toBe("ready")
  expect(stages(last)).toEqual([
    "pull | Download ubuntu:26.04 | done",
    "build:linux | Build the Linux image | done",
    "addon:docker | Add Docker to the Linux image | done",
    "addon:rust | Add Rust to the Linux image | done",
    "node:1 | Start node 1 | done",
  ])
  for (const s of last?.setup ?? []) expect(s.endedAt).toBeGreaterThanOrEqual(s.startedAt ?? Number.NaN)
  // each stage was the active one, in turn, and said so as the sandbox's message
  const labels = ["Download ubuntu:26.04", "Build the Linux image", "Add Docker to the Linux image", "Add Rust to the Linux image", "Start node 1"]
  const active = seen.flatMap((i) => i.setup?.filter((s) => s.state === "active").map((s) => s.label) ?? [])
  expect([...new Set(active)]).toEqual(labels)
  expect([...new Set(seen.slice(0, -1).map((i) => i.message))]).toEqual(labels)
  expect([...new Set(seen.slice(0, -1).map((i) => i.phase))]).toEqual(["building", "starting"])
})

it("lists only the stages a start needs", async () => {
  const { sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.destroy()
  expect(sandbox.info.setup).toBeUndefined()
  await sandbox.setAddons("linux", ["rust"])
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(stages(sandbox.info)).toEqual(["addon:rust | Add Rust to the Linux image | done", "node:1 | Start node 1 | done"])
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
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  const seen = await watch(sandbox, () => sandbox.reset("hard"))
  expect(seen.map((i) => i.phase)).not.toContain("stopped")
  expect(seen[0]?.phase).toBe("resetting")
  expect(stages(seen.at(-1))).toEqual(["node:1 | Start node 1 | done"])
  await sandbox.destroy()
})

it("tells whoever listens for log every line it prints, the builds' output among them, so a page can show the build", async () => {
  const { logs, sandbox } = setup({ linux: ["docker"] })
  const heard: string[] = []
  sandbox.on("log", (l: string) => heard.push(l))
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(heard).toEqual(logs)
  expect(heard).toContain("Preparing the Linux sandbox image")
  expect(heard).toContain("Adding Docker to the Linux image")
  // what FakeDocker's builds print
  expect(heard).toContain("step")
})
