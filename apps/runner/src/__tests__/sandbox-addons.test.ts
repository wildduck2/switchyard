import { afterEach, expect, it } from "bun:test"

import type { ErrorCode } from "@switchyard/kit/protocol"

import { Sandbox, SandboxError } from "../sandbox"
import { memoryStore, type Wanted, type WantedStore } from "../settings"
import { addonRepo, cleanRepos } from "./addon-repo"
import { FakeDocker, readTar } from "./fake-docker"

afterEach(cleanRepos)

function setup(init: Wanted = {}, docker = new FakeDocker(), profiles = addonRepo(), store: WantedStore & { saved?: Wanted[] } = memoryStore(init)) {
  const logs: string[] = []
  const sandbox = new Sandbox(docker, profiles, {}, (l) => logs.push(l), store)
  const heard: Wanted[] = []
  sandbox.on("wanted", (w: Wanted) => heard.push(w))
  return { docker, logs, sandbox, store, heard }
}

/** the execs that ran an add-on's script, removed its files or reset a node, as "node<N> <what>" */
const ran = (d: FakeDocker) =>
  d.execs.flatMap((e) => {
    const node = `node${d.containers.get(e.container)?.Labels["dev.switchyard.node"]}`
    // after `timeout -s KILL <secs>`
    const cmd = e.Cmd.slice(4).join(" ")
    const what = /echo ((?:install|remove|reset)-[a-z]+|profile-reset)/.exec(cmd)?.[1] ?? (cmd.startsWith("rm -f -- ") ? cmd : null)
    return what ? [`${node} ${what}`] : []
  })
const scriptOf = (e: { Cmd: string[] }) => e.Cmd.join(" ")
const until = async (ok: () => boolean) => {
  for (let i = 0; i < 400 && !ok(); i++) await Bun.sleep(5)
  expect(ok()).toBe(true)
}
/** an install of `name` that waits until the test lets it go */
function hold(docker: FakeDocker, name: string) {
  let release = () => {}
  const held = new Promise<void>((r) => (release = r))
  docker.onExec = async (e) => {
    if (scriptOf(e).includes(`install-${name}`)) await held
    return {}
  }
  return () => release()
}

it("names each profile's add-ons to the pages", () => {
  const { sandbox } = setup()
  expect(sandbox.profilesInfo()).toEqual([
    {
      name: "linux",
      title: "Linux",
      maxNodes: 3,
      addons: [
        { name: "docker", title: "Docker", description: "The docker add-on." },
        { name: "rust", title: "Rust", description: "The rust add-on." },
      ],
    },
  ])
})

it("installs an add-on turned on in a running sandbox on each node in turn, its files first, its output in the log", async () => {
  const { docker, logs, sandbox, store } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 2 })
  const filesFirst: boolean[] = []
  docker.onExec = (e) => {
    if (!scriptOf(e).includes("install-docker")) return {}
    const files = docker.containers.get(e.container)?.archives.flatMap((a) => readTar(a)) ?? []
    filesFirst.push(files.some((f) => f.name === "etc/docker.conf" && f.content === "docker"))
    return { out: "Setting up docker-ce\n" }
  }
  const info = await sandbox.setAddons("linux", ["docker"])
  expect(ran(docker)).toEqual(["node1 install-docker", "node2 install-docker"])
  expect(filesFirst).toEqual([true, true])
  expect(info.addons).toEqual([{ name: "docker", state: "ready", version: "1.0" }])
  expect(store.saved).toEqual([{ linux: ["docker"] }])
  expect(logs).toContain("Installing Docker on node 1")
  expect(logs).toContain("Setting up docker-ce")
  expect(logs).toContain("Docker ready on node 2 (1.0)")
})

it("runs an add-on's scripts with its cache, its hash and the helpers on the PATH", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.setAddons("linux", ["rust"])
  const install = docker.execs.find((e) => scriptOf(e).includes("install-rust"))
  expect(install?.Env).toContain("SANDBOX_CACHE=/var/cache/switchyard/rust")
  expect(install?.Env.some((v) => /^SANDBOX_ADDON_HASH=[0-9a-f]{12}$/.test(v))).toBe(true)
  expect(install?.Env).toContain("PATH=/usr/local/lib/sandbox:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin")
  expect(install?.Cmd.slice(4, 6)).toEqual(["sh", "-ec"])
})

it("mounts the add-ons' cache in every node of a profile that has add-ons", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 2 })
  for (const n of [1, 2]) {
    const host = docker.byName(`switchyard-linux-${n}`)?.body.HostConfig as { Mounts?: object[] }
    expect(host.Mounts).toEqual([{ Type: "volume", Source: "switchyard-addons", Target: "/var/cache/switchyard" }])
  }
})

it("takes an add-on turned off off each node in turn: its files, then its remove script", async () => {
  const { docker, sandbox } = setup({ linux: ["docker"] })
  await sandbox.ensure({ profile: "linux", nodes: 2 })
  docker.execs.length = 0
  const info = await sandbox.setAddons("linux", [])
  expect(ran(docker)).toEqual(["node1 rm -f -- /etc/docker.conf", "node1 remove-docker", "node2 rm -f -- /etc/docker.conf", "node2 remove-docker"])
  expect(info.addons).toEqual([])
  expect(sandbox.wanted()).toEqual({})
})

it("a failure on node 2 takes the add-on off every node and leaves the sandbox ready", async () => {
  const { docker, sandbox, heard } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 3 })
  docker.onExec = (e) =>
    scriptOf(e).includes("install-rust") && docker.containers.get(e.container)?.name === "switchyard-linux-2" ? { out: "E: Unable to fetch\n", code: 100 } : {}
  const err = await sandbox.setAddons("linux", ["rust"]).catch((e: unknown) => e)
  const why = "Installing Rust on node 2 failed (exit 100):\nE: Unable to fetch"
  expect(err).toBeInstanceOf(SandboxError)
  expect((err as SandboxError).code).toBe("addon-failed")
  expect((err as SandboxError).message).toBe(why)
  expect(ran(docker)).toEqual([
    "node1 install-rust",
    "node2 install-rust",
    "node1 rm -f -- /etc/rust.conf",
    "node1 remove-rust",
    "node2 rm -f -- /etc/rust.conf",
    "node2 remove-rust",
  ])
  expect(sandbox.wanted()).toEqual({})
  expect(heard.at(-1)).toEqual({})
  expect(sandbox.info.phase).toBe("ready")
  expect(sandbox.info.addons).toEqual([{ name: "rust", state: "failed", error: why }])
})

it("an add-on turned off mid-install ends up removed", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  const release = hold(docker, "rust")
  const on = sandbox.setAddons("linux", ["rust"])
  await until(() => sandbox.info.addons?.[0]?.state === "installing")
  expect(sandbox.info.addons).toEqual([{ name: "rust", state: "installing", node: 1 }])
  const off = sandbox.setAddons("linux", [])
  release()
  await on
  await off
  expect(ran(docker)).toEqual(["node1 install-rust", "node1 rm -f -- /etc/rust.conf", "node1 remove-rust"])
  expect(sandbox.info.addons).toEqual([])
  expect(sandbox.wanted()).toEqual({})
})

it("the last set asked for wins, and every page hears it", async () => {
  const { docker, sandbox, heard } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await Promise.all([sandbox.setAddons("linux", ["docker"]), sandbox.setAddons("linux", ["rust"])])
  expect(heard).toEqual([{ linux: ["docker"] }, { linux: ["rust"] }])
  expect(sandbox.wanted()).toEqual({ linux: ["rust"] })
  expect(ran(docker)).toEqual(["node1 install-rust"])
  expect(sandbox.info.addons).toEqual([{ name: "rust", state: "ready", version: "1.0" }])
})

it("runs commands on a node while an add-on installs, without waiting for the install", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  const release = hold(docker, "rust")
  const on = sandbox.setAddons("linux", ["rust"])
  await until(() => sandbox.info.addons?.[0]?.state === "installing")
  expect((await sandbox.exec("echo hi")).code).toBe(0)
  release()
  await on
})

it("a start brings its nodes to the add-ons the learner has on", async () => {
  const { sandbox } = setup({ linux: ["docker"] })
  const info = await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(info.addons).toEqual([{ name: "docker", state: "ready", version: "1.0" }])
})

it("a lesson's start turns its add-ons on and never turns one off", async () => {
  const { sandbox, store } = setup({ linux: ["docker"] })
  await sandbox.ensure({ profile: "linux", nodes: 1, addons: ["rust"] })
  expect(sandbox.wanted()).toEqual({ linux: ["docker", "rust"] })
  expect(store.saved).toEqual([{ linux: ["docker", "rust"] }])
  expect(sandbox.info.addons?.map((a) => a.state)).toEqual(["ready", "ready"])
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(sandbox.wanted()).toEqual({ linux: ["docker", "rust"] })
})

it("refuses an add-on or a profile it does not have, and changes nothing", async () => {
  const { sandbox, store, heard } = setup({ linux: ["docker"] })
  const asks: [() => Promise<unknown>, ErrorCode, string][] = [
    [
      () => sandbox.setAddons("linux", ["docker", "go"]),
      "unknown-addon",
      'The Linux sandbox has no "go" add-on. Start the runner again with "bunx switchyard-runner@latest" to get the current add-ons.',
    ],
    [
      () => sandbox.ensure({ profile: "linux", nodes: 1, addons: ["go"] }),
      "unknown-addon",
      'The Linux sandbox has no "go" add-on. Start the runner again with "bunx switchyard-runner@latest" to get the current add-ons.',
    ],
    [
      () => sandbox.setAddons("debian", []),
      "unknown-profile",
      'This runner has no "debian" sandbox. Start it again with "bunx switchyard-runner@latest" to get the current profiles.',
    ],
  ]
  for (const [ask, code, message] of asks) {
    const err = (await ask().catch((e: unknown) => e)) as SandboxError
    expect(err.code).toBe(code)
    expect(err.message).toBe(message)
  }
  expect(sandbox.wanted()).toEqual({ linux: ["docker"] })
  expect(store.saved).toEqual([])
  expect(heard).toEqual([])
})

it("forgets the add-ons and profiles in settings that the repo no longer has", () => {
  const { sandbox } = setup({ linux: ["go", "rust"], debian: ["rust"] })
  expect(sandbox.wanted()).toEqual({ linux: ["rust"] })
})

it("keeps the set when settings.json cannot be written, and says so", async () => {
  const store = {
    load: () => ({}),
    save: () => {
      throw new Error("EACCES: permission denied")
    },
  }
  const { sandbox, logs } = setup({}, new FakeDocker(), addonRepo(), store)
  await sandbox.setAddons("linux", ["docker"])
  expect(sandbox.wanted()).toEqual({ linux: ["docker"] })
  expect(logs).toContain("Could not save the add-ons you turned on: EACCES: permission denied")
})

it("raises every node's memory, live, before installing an add-on that needs more", async () => {
  const { docker, sandbox } = setup({}, new FakeDocker(), addonRepo({ extra: { rust: "memory: 3072\n" } }))
  await sandbox.ensure({ profile: "linux", nodes: 2 })
  const updatesSeen: string[] = []
  docker.onExec = (e) => {
    if (scriptOf(e).includes("install-rust")) updatesSeen.push(docker.events.filter((x) => x.startsWith("update ")).join(", "))
    return {}
  }
  await sandbox.setAddons("linux", ["rust"])
  const both = `update switchyard-linux-1 ${3072 * 1024 * 1024}, update switchyard-linux-2 ${3072 * 1024 * 1024}`
  expect(updatesSeen).toEqual([both, both])
  expect(sandbox.info.memory).toBe(3072)
})

it("gives a new sandbox the memory of the add-ons that are on", async () => {
  const { docker, sandbox } = setup({ linux: ["rust"] }, new FakeDocker(), addonRepo({ extra: { rust: "memory: 3072\n" } }))
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  const host = docker.byName("switchyard-linux-1")?.body.HostConfig as { Memory: number } | undefined
  expect(host?.Memory).toBe(3072 * 1024 * 1024)
  expect(docker.events.filter((e) => e.startsWith("update "))).toEqual([])
})

it("a node added after toggles gets exactly the add-ons that are on", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.setAddons("linux", ["docker", "rust"])
  await sandbox.setAddons("linux", ["rust"])
  docker.execs.length = 0
  await sandbox.ensure({ profile: "linux", nodes: 2 })
  expect(ran(docker)).toEqual(["node2 install-rust"])
})

it("a soft reset runs the add-ons' resets on each node, in name order, before the profile's", async () => {
  const { docker, sandbox } = setup({ linux: ["docker", "rust"] })
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  docker.execs.length = 0
  await sandbox.reset("soft")
  expect(ran(docker)).toEqual(["node1 reset-docker", "node1 reset-rust", "node1 profile-reset"])
})
