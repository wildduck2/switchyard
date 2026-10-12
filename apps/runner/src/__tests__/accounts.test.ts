import { describe, expect, it } from "bun:test"

import { parseProfile } from "@switchyard/kit/profile"

import { accountEnv, accountOf, ROOT } from "../accounts"

const profile = (extra = "") =>
  parseProfile(
    `name: linux\ntitle: Linux\ndescription: L.\nbase: ubuntu\nprepare: "true"\nentrypoint: [sleep, infinity]\nshell: [bash, -l]\nready: { run: "true" }\nreset: "true"\n${extra}`,
    "p.yaml",
  )

describe("accountOf", () => {
  it("is the profile's user in their home, and root when root is asked for", () => {
    const p = profile("user: learner\n")
    expect(accountOf(p)).toEqual({ user: "learner", home: "/home/learner" })
    expect(accountOf(p, "user")).toEqual({ user: "learner", home: "/home/learner" })
    expect(accountOf(p, "root")).toEqual(ROOT)
  })
  it("is root for a profile without a user", () => {
    expect(accountOf(profile())).toEqual({ user: "root", home: "/root" })
    expect(accountOf(profile(), "root")).toEqual(ROOT)
  })
})

it("sets what a login sets", () => {
  expect(accountEnv({ user: "learner", home: "/home/learner" })).toEqual(["HOME=/home/learner", "USER=learner", "LOGNAME=learner"])
})
