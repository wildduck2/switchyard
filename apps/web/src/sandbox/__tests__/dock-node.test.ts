import { describe, expect, it } from "bun:test"

import { memoryStore } from "@/lib/__tests__/memory-store"
import { saveNode, savedNode } from "../dock-node"

describe("the dock's node", () => {
  it("is node 1 until the learner picks another, then the one picked, after a reload too", () => {
    const s = memoryStore()
    expect(savedNode(s)).toBe(1)
    saveNode(3, s)
    expect(savedNode(s)).toBe(3)
  })

  it("is node 1 when what was kept is not a node", () => {
    const s = memoryStore()
    for (const bad of ["x", "0", "-2", "2.5", ""]) {
      s.map.set("switchyard.terminal.node", bad)
      expect(savedNode(s)).toBe(1)
    }
  })
})
