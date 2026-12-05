import { expect, test } from "bun:test"

import { createAnchor, findMatch } from "../anchor"

test("createAnchor captures the quote with a window of surrounding context", () => {
  const t = "The quick brown fox jumps over the lazy dog"
  expect(createAnchor(t, 4, 9, 4)).toEqual({ quote: "quick", prefix: "The ", suffix: " bro" })
})

test("createAnchor clamps the context window at the ends of the text", () => {
  const t = "hello world"
  expect(createAnchor(t, 0, 5, 10)).toEqual({ quote: "hello", prefix: "", suffix: " world" })
})

test("findMatch returns the range of the single occurrence", () => {
  expect(findMatch("alpha beta gamma", { quote: "beta", prefix: "alpha ", suffix: " gamma" })).toEqual({ start: 6, end: 10 })
})

test("findMatch disambiguates repeated quotes by their context", () => {
  const t = "red ball and blue ball"
  expect(findMatch(t, { quote: "ball", prefix: "blue ", suffix: "" })).toEqual({ start: 18, end: 22 })
})

test("findMatch returns null when the quote is gone (an orphan)", () => {
  expect(findMatch("hello world", { quote: "xyzzy", prefix: "", suffix: "" })).toBeNull()
})

test("findMatch orphans a unique occurrence whose context no longer matches (wrong is worse than absent)", () => {
  // the lesson once read "red ball"; an edit left only "blue ball" -- the highlight must orphan, not jump to it
  expect(findMatch("now only the blue ball remains", { quote: "ball", prefix: "red ", suffix: "" })).toBeNull()
})

test("findMatch still matches when the context around the quote is intact after a small edit", () => {
  // the prefix is unchanged next to the quote; a change further out must not orphan it
  const anchor = { quote: "fox", prefix: "the quick brown ", suffix: " jumps" }
  expect(findMatch("a lazy quick brown fox jumps far", anchor)).toEqual({ start: 19, end: 22 })
})
