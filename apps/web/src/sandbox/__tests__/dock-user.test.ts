import { describe, expect, it } from "bun:test"

import { memoryStore } from "@/lib/__tests__/memory-store"
import { dockAs, saveAs, savedAs } from "../dock-user"

describe("the dock's account", () => {
  it("is the user's until the learner picks root's, then the one picked, after a reload too", () => {
    const s = memoryStore()
    expect(savedAs(s)).toBe("user")
    saveAs("root", s)
    expect(savedAs(s)).toBe("root")
    saveAs("user", s)
    expect(savedAs(s)).toBe("user")
  })

  it("is the user's when what was kept is not an account", () => {
    const s = memoryStore()
    for (const bad of ["admin", "ROOT", "", "1"]) {
      s.map.set("switchyard.terminal.as", bad)
      expect(savedAs(s)).toBe("user")
    }
  })

  it("is root's only on a profile with a user to switch from", () => {
    expect(dockAs("learner", "root")).toBe("root")
    expect(dockAs("learner", "user")).toBe("user")
    expect(dockAs(undefined, "root")).toBe("user")
  })
})
