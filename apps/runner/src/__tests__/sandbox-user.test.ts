import { afterEach, expect, it } from "bun:test"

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
