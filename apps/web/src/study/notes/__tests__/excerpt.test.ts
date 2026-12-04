import { expect, test } from "bun:test"

import { excerptFromDoc, isEmptyDoc } from "../excerpt"

type Child = string | { type: "hardBreak" }
const para = (...children: Child[]) => ({ type: "paragraph", content: children.map((c) => (typeof c === "string" ? { type: "text", text: c } : c)) })
const doc = (content: unknown[]) => ({ type: "doc", content })

test("excerpt joins text across blocks and collapses whitespace", () => {
  expect(excerptFromDoc(doc([para("Hello   world"), para("second")]))).toBe("Hello world second")
})

test("excerpt truncates to max with an ellipsis", () => {
  expect(excerptFromDoc(doc([para("abcdefghij")]), 5)).toBe("abcde…")
})

test("excerpt of an empty or missing doc is an empty string", () => {
  expect(excerptFromDoc(doc([]))).toBe("")
  expect(excerptFromDoc(null)).toBe("")
  expect(excerptFromDoc(undefined)).toBe("")
})

test("a doc with only whitespace, no blocks, or nothing is empty", () => {
  expect(isEmptyDoc(doc([para("   ")]))).toBe(true)
  expect(isEmptyDoc(doc([]))).toBe(true)
  expect(isEmptyDoc(null)).toBe(true)
})

test("a doc with text is not empty", () => {
  expect(isEmptyDoc(doc([para("hi")]))).toBe(false)
})

test("nested list text is collected, not hidden", () => {
  const nested = doc([{ type: "bulletList", content: [{ type: "listItem", content: [para("item one")] }] }])
  expect(excerptFromDoc(nested)).toBe("item one")
  expect(isEmptyDoc(nested)).toBe(false)
})
