import { expect, test } from "bun:test"

import { clampCorner, clampSize, MIN_SIZE } from "../study-popup"

const size = { w: 360, h: 400 }
const viewport = { w: 1000, h: 800 }

test("a corner inside the viewport is left alone", () => {
  expect(clampCorner({ right: 200, bottom: 150 }, size, viewport)).toEqual({ right: 200, bottom: 150 })
})

test("a corner that would push the far edge off screen is pulled back by the margin", () => {
  expect(clampCorner({ right: 9999, bottom: 9999 }, size, viewport)).toEqual({ right: 1000 - 360 - 16, bottom: 800 - 400 - 16 })
})

test("a corner tighter than the margin is pushed out to the margin", () => {
  expect(clampCorner({ right: -50, bottom: -50 }, size, viewport)).toEqual({ right: 16, bottom: 16 })
})

test("a popup larger than the viewport is pinned to the bottom-right margin", () => {
  expect(clampCorner({ right: 500, bottom: 500 }, { w: 2000, h: 2000 }, { w: 400, h: 400 })).toEqual({ right: 16, bottom: 16 })
})

test("clampSize leaves a size that fits the viewport alone", () => {
  expect(clampSize({ w: 400, h: 420 }, { w: 1000, h: 800 })).toEqual({ w: 400, h: 420 })
})

test("clampSize does not let the card fall below its minimum", () => {
  expect(clampSize({ w: 100, h: 80 }, { w: 1000, h: 800 })).toEqual({ w: MIN_SIZE.w, h: MIN_SIZE.h })
})

test("clampSize keeps the card within the viewport margins", () => {
  expect(clampSize({ w: 5000, h: 5000 }, { w: 500, h: 600 })).toEqual({ w: 500 - 32, h: 600 - 32 })
})
