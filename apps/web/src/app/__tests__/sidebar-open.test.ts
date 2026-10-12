import { describe, expect, it } from "bun:test"

import { memoryStore } from "@/lib/__tests__/memory-store"
import { saveTree, savedTree, treeToOpen } from "../sidebar-open"

describe("what a course's sidebar keeps open", () => {
  it("is kept per course, across reloads", () => {
    const s = memoryStore()
    saveTree("rust", { modules: ["ownership", "structs"], parts: ["Basics"] }, s)
    expect(savedTree("rust", s)).toEqual({ modules: ["ownership", "structs"], parts: ["Basics"] })
    expect(savedTree("docker", s)).toBeNull()
  })

  it("is nothing when what was kept does not read as a tree", () => {
    const s = memoryStore()
    for (const bad of ["{oops", "null", JSON.stringify({ modules: "ownership", parts: [] }), JSON.stringify({ modules: [1], parts: [] })]) {
      s.map.set("switchyard.sidebar.rust", bad)
      expect(savedTree("rust", s)).toBeNull()
    }
  })
})

describe("what the tree opens with", () => {
  it("the first time, opens the module on screen and its part, else the first module", () => {
    expect(treeToOpen(null, "ownership", "getting-started", "Basics")).toEqual({ modules: new Set(["ownership"]), parts: new Set(["Basics"]) })
    expect(treeToOpen(null, null, "getting-started", "Basics")).toEqual({ modules: new Set(["getting-started"]), parts: new Set(["Basics"]) })
  })

  it("after a reload, opens what was open, with the module on screen and its part added", () => {
    const kept = { modules: ["structs"], parts: ["Advanced"] }
    expect(treeToOpen(kept, "ownership", "getting-started", "Basics")).toEqual({
      modules: new Set(["structs", "ownership"]),
      parts: new Set(["Advanced", "Basics"]),
    })
  })

  it("after a reload off every module, opens what was open and nothing more, even with all of it closed", () => {
    expect(treeToOpen({ modules: [], parts: [] }, null, "getting-started", "Basics")).toEqual({ modules: new Set(), parts: new Set() })
  })

  it("opens no module in a course with none", () => {
    expect(treeToOpen(null, null, undefined, null)).toEqual({ modules: new Set(), parts: new Set() })
  })
})
