import { describe, expect, it } from "bun:test"

import { addonSets } from "../verify-addons"

describe("verify's add-ons", () => {
  it("sets each lesson's exact add-ons, then puts back the learner's for every profile it changed", async () => {
    const calls: string[] = []
    const sets = addonSets(
      async (profile, addons) => {
        calls.push(`${profile}: ${addons.join(",")}`)
      },
      { linux: ["docker"] },
    )
    await sets.exact({ profile: "linux", nodes: 1, addons: ["rust"] })
    await sets.exact({ profile: "linux", nodes: 1 })
    await sets.exact({ profile: "linux", nodes: 2 })
    await sets.exact({ profile: "docker", nodes: 3 })
    await sets.restore()
    expect(calls).toEqual(["linux: rust", "linux: ", "linux: docker"])
  })

  it("leaves a learner's set alone when the lessons ask for the same, and takes names in any order", async () => {
    const calls: string[] = []
    const sets = addonSets(
      async (profile, addons) => {
        calls.push(`${profile}: ${addons.join(",")}`)
      },
      { linux: ["docker", "rust"] },
    )
    await sets.exact({ profile: "linux", nodes: 1, addons: ["rust", "docker"] })
    await sets.restore()
    expect(calls).toEqual([])
  })

  it("puts the learner's set back after a set that failed to go on", async () => {
    const calls: string[] = []
    const sets = addonSets(async (profile, addons) => {
      calls.push(`${profile}: ${addons.join(",")}`)
      if (addons.includes("rust")) throw new Error("Installing Rust on node 1 failed (exit 1)")
    }, {})
    await expect(sets.exact({ profile: "linux", nodes: 1, addons: ["rust"] })).rejects.toThrow("Installing Rust")
    await sets.restore()
    expect(calls).toEqual(["linux: rust", "linux: "])
  })
})
