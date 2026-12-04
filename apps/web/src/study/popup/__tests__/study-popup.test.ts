import { expect, test } from "bun:test"

import { clampToViewport } from "../study-popup"

const size = { w: 360, h: 400 }
const viewport = { w: 1000, h: 800 }

test("a position inside the viewport is left alone", () => {
  expect(clampToViewport({ x: 200, y: 150 }, size, viewport)).toEqual({ x: 200, y: 150 })
})

test("a position off the right or bottom is pulled back by the margin", () => {
  expect(clampToViewport({ x: 9999, y: 9999 }, size, viewport)).toEqual({ x: 1000 - 360 - 16, y: 800 - 400 - 16 })
})

test("a negative position is pushed in to the margin", () => {
  expect(clampToViewport({ x: -50, y: -50 }, size, viewport)).toEqual({ x: 16, y: 16 })
})

test("a popup larger than the viewport is pinned to the top-left margin", () => {
  expect(clampToViewport({ x: 500, y: 500 }, { w: 2000, h: 2000 }, { w: 400, h: 400 })).toEqual({ x: 16, y: 16 })
})
