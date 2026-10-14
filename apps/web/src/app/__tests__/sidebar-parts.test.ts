import { describe, expect, it } from "bun:test"

import { partToOpen } from "../sidebar-parts"

const groups = [
  { part: "Foundations", modules: [{ module: { id: "basics" } }, { module: { id: "images" } }] },
  { part: "Networking", modules: [{ module: { id: "bridges" } }] },
]

describe("partToOpen", () => {
  it("opens the part that holds the module on screen", () => {
    expect(partToOpen(groups, "bridges")).toBe("Networking")
    expect(partToOpen(groups, "images")).toBe("Foundations")
  })
  it("opens the first part outside every module, or for a module it does not know", () => {
    expect(partToOpen(groups, null)).toBe("Foundations")
    expect(partToOpen(groups, "gone")).toBe("Foundations")
  })
  it("opens nothing in a course without parts", () => {
    expect(partToOpen([{ part: undefined, modules: [{ module: { id: "basics" } }] }], "basics")).toBeNull()
    expect(partToOpen([], null)).toBeNull()
  })
})
