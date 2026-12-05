import { expect, test } from "bun:test"

import { buildRuns, type TreeAdapter } from "../block-runs"
import { INLINE, SKIP } from "../mark-plugin"

// a tiny tree model: a string is a text node, an object is an element
type El = { tag: string; kids: (El | string)[] }
const a: TreeAdapter<El, string> = {
  isText: (n): n is string => typeof n === "string",
  value: (t) => t,
  tagName: (n) => (n as El).tag,
  children: (n) => (n as El).kids,
}
const runs = (root: El) => buildRuns<El, string>(root, a, INLINE, SKIP)

test("one paragraph is one run joining its inline text across an element", () => {
  const r = runs({ tag: "root", kids: [{ tag: "p", kids: ["use the ", { tag: "strong", kids: ["docker"] }, " command"] }] })
  expect(r).toHaveLength(1)
  expect(r[0].text).toBe("use the docker command")
  expect(r[0].segs.map((s) => s.start)).toEqual([0, 8, 14])
})

test("two sibling blocks are two separate runs", () => {
  const r = runs({
    tag: "root",
    kids: [
      { tag: "p", kids: ["one"] },
      { tag: "p", kids: ["two"] },
    ],
  })
  expect(r.map((x) => x.text)).toEqual(["one", "two"])
})

test("an inline code span contributes nothing and does not break the run", () => {
  const r = runs({ tag: "root", kids: [{ tag: "p", kids: ["a ", { tag: "code", kids: ["x"] }, " b"] }] })
  expect(r).toHaveLength(1)
  expect(r[0].text).toBe("a  b")
  expect(r[0].segs).toHaveLength(2)
})

test("a nested block inside a list item is its own run", () => {
  const r = runs({ tag: "root", kids: [{ tag: "li", kids: ["item", { tag: "ul", kids: [{ tag: "li", kids: ["child"] }] }] }] })
  expect(r.map((x) => x.text)).toEqual(["item", "child"])
})

test("a fenced pre block is skipped entirely", () => {
  const r = runs({
    tag: "root",
    kids: [
      { tag: "pre", kids: [{ tag: "code", kids: ["big block"] }] },
      { tag: "p", kids: ["after"] },
    ],
  })
  expect(r.map((x) => x.text)).toEqual(["after"])
})
