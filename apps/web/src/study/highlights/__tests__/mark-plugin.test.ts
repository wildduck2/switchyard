import { expect, test } from "bun:test"

import { type Hast, type HastNode, type MarkAnchor, rehypeHighlights } from "../mark-plugin"

const p = (text: string): Hast => ({
  type: "root",
  children: [{ type: "element", tagName: "p", properties: {}, children: [{ type: "text", value: text }] }],
})
const anchor = (over: Partial<MarkAnchor>): MarkAnchor => ({ id: "h1", color: "yellow", quote: "", prefix: "", suffix: "", ...over })

function kids(tree: Hast) {
  const el = tree.children[0]
  if (el.type !== "element") throw new Error("expected element")
  return el.children
}

test("wraps a matching quote in a mark carrying its color class and id", () => {
  const tree = p("alpha beta gamma")
  rehypeHighlights([anchor({ quote: "beta", prefix: "alpha ", suffix: " gamma" })])(tree)
  const children = kids(tree)
  expect(children.map((c) => (c.type === "text" ? c.value : c.tagName))).toEqual(["alpha ", "mark", " gamma"])
  const mark = children[1]
  if (mark.type !== "element") throw new Error("expected mark")
  expect(mark.properties).toMatchObject({ "data-hl": "h1", className: ["study-hl", "study-hl-yellow"] })
  expect(mark.children[0]).toEqual({ type: "text", value: "beta" })
})

test("no anchors leaves the tree byte-for-byte unchanged", () => {
  const tree = p("hello world")
  const before = JSON.stringify(tree)
  rehypeHighlights([])(tree)
  expect(JSON.stringify(tree)).toBe(before)
})

test("an orphan quote (not present) changes nothing", () => {
  const tree = p("hello world")
  rehypeHighlights([anchor({ quote: "xyzzy" })])(tree)
  expect(kids(tree)).toHaveLength(1)
})

test("does not paint inside code or pre", () => {
  const tree: Hast = {
    type: "root",
    children: [{ type: "element", tagName: "code", properties: {}, children: [{ type: "text", value: "beta" }] }],
  }
  rehypeHighlights([anchor({ quote: "beta" })])(tree)
  const code = tree.children[0]
  if (code.type !== "element") throw new Error("expected code")
  expect(code.children).toEqual([{ type: "text", value: "beta" }])
})

test("a repeated quote paints only where its context matches, not in a sibling block", () => {
  const tree: Hast = {
    type: "root",
    children: [
      { type: "element", tagName: "p", properties: {}, children: [{ type: "text", value: "first you build the container by hand" }] },
      { type: "element", tagName: "p", properties: {}, children: [{ type: "text", value: "later you run the container with a flag" }] },
    ],
  }
  rehypeHighlights([anchor({ quote: "the container", prefix: "first you build ", suffix: " by hand" })])(tree)
  const markCount = (n: HastNode) => (n.type === "element" ? n.children.filter((c) => c.type === "element" && c.tagName === "mark").length : 0)
  expect(markCount(tree.children[0])).toBe(1)
  expect(markCount(tree.children[1])).toBe(0)
})

test("paints a quote that spans an inline element, across all three text nodes", () => {
  const tree: Hast = {
    type: "root",
    children: [
      {
        type: "element",
        tagName: "p",
        properties: {},
        children: [
          { type: "text", value: "use the " },
          { type: "element", tagName: "strong", properties: {}, children: [{ type: "text", value: "docker" }] },
          { type: "text", value: " command here" },
        ],
      },
    ],
  }
  rehypeHighlights([anchor({ quote: "the docker command", prefix: "use ", suffix: " here" })])(tree)
  const children = kids(tree)
  expect(children.map((c) => (c.type === "text" ? c.value : c.tagName))).toEqual(["use ", "mark", "strong", "mark", " here"])
  const strong = children[2]
  if (strong.type !== "element") throw new Error("expected strong")
  expect(strong.children[0]).toMatchObject({ tagName: "mark", children: [{ type: "text", value: "docker" }] })
  // every piece carries the one highlight's id, so a click on any of them finds the same highlight
  const ids = children.filter((c) => c.type === "element" && c.tagName === "mark").map((c) => (c as { properties: { "data-hl": string } }).properties["data-hl"])
  expect(ids).toEqual(["h1", "h1"])
})

test("a highlight that carries a note gets the noted class so it can show an indicator", () => {
  const tree = p("alpha beta gamma")
  rehypeHighlights([anchor({ quote: "beta", prefix: "alpha ", suffix: " gamma", noted: true })])(tree)
  const mark = kids(tree)[1]
  if (mark.type !== "element") throw new Error("expected mark")
  expect(mark.properties).toMatchObject({ className: ["study-hl", "study-hl-yellow", "study-hl-noted"] })
})

test("does not run a highlight across a paragraph break", () => {
  const tree: Hast = {
    type: "root",
    children: [
      { type: "element", tagName: "p", properties: {}, children: [{ type: "text", value: "end of one" }] },
      { type: "element", tagName: "p", properties: {}, children: [{ type: "text", value: "start of two" }] },
    ],
  }
  // the quote only exists if the two blocks are joined; scoped per block it must not match
  rehypeHighlights([anchor({ quote: "one start", prefix: "end of ", suffix: " of two" })])(tree)
  const marks = tree.children.filter((b) => b.type === "element" && b.children.some((c) => c.type === "element" && c.tagName === "mark"))
  expect(marks).toHaveLength(0)
})

test("marks two highlights in one text node in reading order", () => {
  const tree = p("one two three four")
  rehypeHighlights([anchor({ id: "b", quote: "three", prefix: "two ", suffix: " four" }), anchor({ id: "a", quote: "one", prefix: "", suffix: " two" })])(tree)
  const seq = kids(tree).map((c) => (c.type === "text" ? c.value : `mark:${(c.properties as { "data-hl": string })["data-hl"]}`))
  expect(seq).toEqual(["mark:a", " two ", "mark:b", " four"])
})
