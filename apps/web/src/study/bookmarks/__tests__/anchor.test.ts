import { expect, test } from "bun:test"

import { pickAnchor } from "../anchor"

const hs = (...tops: number[]) => tops.map((top, i) => ({ id: `h${i}`, text: `H${i}`, top }))

test("picks the last heading at or above the threshold line", () => {
  expect(pickAnchor(hs(-50, 80, 400), 120)).toEqual({ id: "h1", text: "H1" })
})

test("before the first heading scrolls up to the line, it picks the first heading", () => {
  expect(pickAnchor(hs(300, 600), 120)).toEqual({ id: "h0", text: "H0" })
})

test("with no headings there is no anchor", () => {
  expect(pickAnchor([], 120)).toBeNull()
})
