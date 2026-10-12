import { afterEach, expect, it } from "bun:test"

import { WRITE_SCRIPT } from "../accounts"
import { Sandbox } from "../sandbox"
import { memoryStore } from "../settings"
import { addonRepo, cleanRepos, LINUX } from "./addon-repo"
import { FakeDocker } from "./fake-docker"

/** the linux profile as the learner's */
const LEARNER = `${LINUX}user: learner\nworkdir: /home/learner/lab\n`

afterEach(cleanRepos)

function setup(linux = LEARNER) {
  const docker = new FakeDocker()
  const sandbox = new Sandbox(docker, addonRepo({ linux }), {}, () => {}, memoryStore({}))
  return { docker, sandbox }
}

it("tells the app the account a profile's terminals run as, and nothing for one that runs as root", () => {
  expect(
    setup()
      .sandbox.profilesInfo()
      .find((p) => p.name === "linux")?.user,
  ).toBe("learner")
  expect(
    setup(LINUX)
      .sandbox.profilesInfo()
      .find((p) => p.name === "linux"),
  ).not.toHaveProperty("user")
})

/** the execs whose command has `what` in it */
const execsOf = (d: FakeDocker, what: string) => d.execs.filter((e) => e.Cmd.join(" ").includes(what))

it("runs a lesson's checks as the profile's user, in their home, with what a login sets", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.exec("echo check")
  const [e] = execsOf(docker, "echo check")
  expect(e).toMatchObject({ User: "learner", WorkingDir: "/home/learner" })
  expect(e.Env).toEqual(["HOME=/home/learner", "USER=learner", "LOGNAME=learner"])
})

it("runs a lesson's checks as root for a profile without a user", async () => {
  const { docker, sandbox } = setup(LINUX)
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.exec("echo check")
  expect(execsOf(docker, "echo check")[0]).toMatchObject({ User: "root", WorkingDir: "/root" })
})

it("makes the workdir as the user, and runs readiness and the reset as root", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(execsOf(docker, "mkdir -p /home/learner/lab")[0]).toMatchObject({ User: "learner" })
  expect(execsOf(docker, "echo base")[0]).toMatchObject({ User: "root" })
  await sandbox.reset("soft")
  expect(execsOf(docker, "echo profile-reset")[0]).toMatchObject({ User: "root" })
})

it("writes as root, and gives the user what it writes in their home, and nothing a .. takes out of it", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.write("/home/learner/lab/a/main.rs", "fn main() {}")
  await sandbox.write("/etc/motd", "hi", { mode: 0o600 })
  await sandbox.write("/home/learner/../../etc/x", "hi")
  const writes = docker.execs.filter((e) => e.Cmd.includes(WRITE_SCRIPT))
  expect(writes.map((e) => [e.User, ...e.Cmd.slice(-4)])).toEqual([
    ["root", "/home/learner/lab/a/main.rs", "fn main() {}", "644", "learner"],
    ["root", "/etc/motd", "hi", "600", ""],
    ["root", "/etc/x", "hi", "644", ""],
  ])
})
