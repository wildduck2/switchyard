import { describe, expect, it } from "bun:test"

import { addonLine, switched } from "../addons-panel"

describe("an add-on's line on the sandbox page", () => {
  it("says where it is, in the page's own words", () => {
    expect(addonLine(undefined, true, false)).toEqual({ text: "Installs when the sandbox starts", tone: "off" })
    expect(addonLine({ name: "rust", state: "waiting" }, true, false)).toEqual({ text: "Installs when the sandbox starts", tone: "off" })
    expect(addonLine({ name: "rust", state: "waiting" }, true, true)).toEqual({ text: "Installing…", tone: "busy" })
    expect(addonLine({ name: "rust", state: "installing", node: 2 }, true, true)).toEqual({ text: "Installing on node 2…", tone: "busy" })
    expect(addonLine({ name: "docker", state: "ready", version: "29.8.1" }, true, true)).toEqual({ text: "On · 29.8.1", tone: "ok" })
    expect(addonLine({ name: "docker", state: "removing" }, false, true)).toEqual({ text: "Removing…", tone: "busy" })
  })

  it("shows a failed install's first line, and nothing for one that is off", () => {
    const error = "Installing Rust on node 1 failed (exit 1):\nE: Unable to fetch"
    expect(addonLine({ name: "rust", state: "failed", error }, false, true)).toEqual({ text: "Installing Rust on node 1 failed (exit 1).", tone: "bad" })
    expect(addonLine(undefined, false, true)).toBeNull()
  })
})

describe("the set a switch asks for", () => {
  it("adds or takes away its own add-on, and keeps the others, in name order", () => {
    expect(switched(["rust"], "docker", true)).toEqual(["docker", "rust"])
    expect(switched(["docker", "rust"], "docker", false)).toEqual(["rust"])
    expect(switched(["rust"], "rust", true)).toEqual(["rust"])
    expect(switched([], "rust", false)).toEqual([])
  })
})
