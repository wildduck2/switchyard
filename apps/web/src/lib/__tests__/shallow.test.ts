import { describe, expect, it } from "bun:test"

import { shallowEqual } from "../shallow"

describe("shallowEqual", () => {
  it("holds for the same value, and for objects whose keys hold the very same values", () => {
    const nodes = [{ n: 1 }]
    expect(shallowEqual(3, 3)).toBe(true)
    expect(shallowEqual("ready", "ready")).toBe(true)
    expect(shallowEqual({ tone: "ok", nodes }, { tone: "ok", nodes })).toBe(true)
  })

  it("fails for a changed value, a key more or less, or an equal but separate object inside", () => {
    expect(shallowEqual({ tone: "ok" }, { tone: "busy" })).toBe(false)
    expect(shallowEqual({ tone: "ok" }, { tone: "ok", label: "x" })).toBe(false)
    expect(shallowEqual({ nodes: [{ n: 1 }] }, { nodes: [{ n: 1 }] })).toBe(false)
    expect(shallowEqual(null, {})).toBe(false)
    expect(shallowEqual(1, "1")).toBe(false)
  })
})
