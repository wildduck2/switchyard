import { expect, test } from "bun:test"

import { clampCorner } from "../study-popup"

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
