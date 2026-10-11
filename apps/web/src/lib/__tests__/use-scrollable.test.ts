import { describe, expect, test } from "bun:test"

import { type Extent, overflows } from "../use-scrollable"

/** a box that fits, which the cases below vary one number of */
const fits: Extent = { scrollWidth: 400, clientWidth: 400, scrollHeight: 200, clientHeight: 200 }

describe("overflows", () => {
  test("a box whose content fits does not scroll", () => {
    expect(overflows(fits)).toBe(false)
  })

  test("a long line is horizontal overflow", () => {
    expect(overflows({ ...fits, scrollWidth: 900 })).toBe(true)
  })

  test("content taller than the box is vertical overflow", () => {
    expect(overflows({ ...fits, scrollHeight: 2000 })).toBe(true)
  })

  test("either direction alone is enough", () => {
    expect(overflows({ ...fits, scrollWidth: 401.5, scrollHeight: 2000 })).toBe(true)
  })

  test("a difference under a pixel is not overflow", () => {
    // what a fractional device ratio or a scrollbar measured a hair wide leaves behind on a box
    // that fits; counting it would give a tab stop to every table on the page
    expect(overflows({ ...fits, scrollWidth: 400.5 })).toBe(false)
    expect(overflows({ ...fits, scrollHeight: 200.75 })).toBe(false)
    expect(overflows({ ...fits, scrollWidth: 401 })).toBe(false)
  })

  test("just over a pixel is", () => {
    expect(overflows({ ...fits, scrollWidth: 401.5 })).toBe(true)
  })

  test("content smaller than the box is not overflow either", () => {
    // a box with a minimum height taller than its content reports a scrollHeight below clientHeight
    expect(overflows({ ...fits, scrollHeight: 10 })).toBe(false)
  })
})
