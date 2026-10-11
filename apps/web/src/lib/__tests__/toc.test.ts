import { describe, expect, it } from "bun:test"

import { activeHeading, tocPath } from "../toc"

describe("activeHeading", () => {
  const at = (tops: number[], atBottom = false) => activeHeading(tops, { threshold: 100, atBottom, view: 800 })

  it("is the last heading scrolled up to the threshold", () => {
    expect(at([-300, 50, 400])).toBe(1)
    expect(at([-300, 100, 400])).toBe(1)
  })

  it("is none while every heading is still below the threshold", () => {
    expect(at([150, 400])).toBe(-1)
    expect(at([])).toBe(-1)
  })

  it("at the end of the page, is the last heading in view, which may never reach the threshold", () => {
    expect(at([-300, 50, 400, 700], true)).toBe(3)
    expect(at([-300, 50, 400, 900], true)).toBe(2)
  })
})

describe("tocPath", () => {
  const row = (top: number, bottom: number, depth = 1) => ({ top, bottom, depth })

  it("draws one line down the entries, across the gaps between them", () => {
    expect(tocPath([row(6, 26), row(38, 58)])).toEqual({ d: "M1 6 L1 26 L1 38 L1 58", width: 2, height: 58 })
  })

  it("does not repeat a point where one entry ends at the next one's top", () => {
    expect(tocPath([row(6, 26), row(26, 46)])?.d).toBe("M1 6 L1 26 L1 46")
  })

  it("steps in for a subheading and back out after it", () => {
    expect(tocPath([row(6, 26), row(38, 58, 2), row(70, 90)])).toEqual({ d: "M1 6 L1 26 L13 38 L13 58 L1 70 L1 90", width: 14, height: 90 })
  })

  it("is nothing for no entries", () => {
    expect(tocPath([])).toBeNull()
  })
})
