import { describe, expect, it } from "bun:test"

import { scrollForThumb, thumbGeometry } from "../overlay-scrollbar"

describe("thumbGeometry", () => {
  it("draws no thumb when everything fits", () => {
    expect(thumbGeometry({ scrollTop: 0, scrollHeight: 400, clientHeight: 400 })).toBeNull()
    // a box rounded a pixel taller than its view still has nothing to scroll
    expect(thumbGeometry({ scrollTop: 0, scrollHeight: 401, clientHeight: 400 })).toBeNull()
  })

  it("sizes the thumb as the share of the content in view, and moves it with the scroll", () => {
    const m = { scrollHeight: 1600, clientHeight: 400 }
    expect(thumbGeometry({ ...m, scrollTop: 0 })).toEqual({ size: 100, offset: 0 })
    expect(thumbGeometry({ ...m, scrollTop: 600 })).toEqual({ size: 100, offset: 150 })
    expect(thumbGeometry({ ...m, scrollTop: 1200 })).toEqual({ size: 100, offset: 300 })
  })

  it("keeps a long list's thumb big enough to see and grab", () => {
    expect(thumbGeometry({ scrollTop: 0, scrollHeight: 40_000, clientHeight: 400 })).toEqual({ size: 24, offset: 0 })
    expect(thumbGeometry({ scrollTop: 39_600, scrollHeight: 40_000, clientHeight: 400 })).toEqual({ size: 24, offset: 376 })
  })

  it("holds the thumb inside the track while the list bounces past either end", () => {
    const m = { scrollHeight: 1600, clientHeight: 400 }
    expect(thumbGeometry({ ...m, scrollTop: -40 })?.offset).toBe(0)
    expect(thumbGeometry({ ...m, scrollTop: 1300 })?.offset).toBe(300)
  })
})

describe("scrollForThumb", () => {
  it("turns a drag of the thumb into the scroll that moves it as far", () => {
    // a 100px thumb on a 400px track has 300px to travel over 1200px of scroll
    expect(scrollForThumb(30, { scrollHeight: 1600, clientHeight: 400 })).toBe(120)
    expect(scrollForThumb(-30, { scrollHeight: 1600, clientHeight: 400 })).toBe(-120)
  })

  it("does not scroll what cannot", () => {
    expect(scrollForThumb(30, { scrollHeight: 400, clientHeight: 400 })).toBe(0)
  })
})
