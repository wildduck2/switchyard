import { describe, expect, it } from "bun:test"

import { fitSize } from "../index"

describe("fitSize", () => {
  it("keeps a label that fits at the size it was given", () => {
    expect(fitSize(14, 200, 120)).toBe(14)
    expect(fitSize(14, 200, 200)).toBe(14)
  })

  it("shrinks a label that runs past its box to the box's width", () => {
    expect(fitSize(12, 150, 200)).toBe(9)
  })

  it("stops at three quarters of the size, leaving a label too long for its box to show as one", () => {
    expect(fitSize(12, 100, 400)).toBe(9)
  })
})
