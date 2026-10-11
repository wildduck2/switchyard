import { describe, expect, it } from "bun:test"

import { headingId } from "../heading-id"

const text = (value: string) => ({ type: "text", value })
const el = (tagName: string, ...children: unknown[]) => ({ type: "element", tagName, children })

describe("headingId", () => {
  it("is the heading's words, lowercased and joined by dashes", () => {
    expect(headingId(el("h2", text("Stack and heap")))).toBe("stack-and-heap")
  })

  it("reads the words inside code, links and emphasis, as the reader sees them", () => {
    expect(headingId(el("h2", text("The "), el("code", text("Box<T>")), text(" type")))).toBe("the-box-t-type")
    expect(headingId(el("h3", el("a", text("Module 3")), text(": "), el("em", text("ownership"))))).toBe("module-3-ownership")
  })

  it("drops what is not a letter or a digit at either end", () => {
    expect(headingId(el("h2", text("  What `&str` is? ")))).toBe("what-str-is")
    expect(headingId(el("h2"))).toBe("")
  })
})
