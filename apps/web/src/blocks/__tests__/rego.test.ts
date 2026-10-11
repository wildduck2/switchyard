import { describe, expect, it } from "bun:test"
import { StringStream } from "@codemirror/language"

import { rego } from "../rego"

/** each token of one line with its style, spaces left out */
const tokens = (line: string) => {
  const s = new StringStream(line, 2, 2)
  const out: [string, string | null][] = []
  while (!s.eol()) {
    const style = rego.token(s)
    const text = s.current()
    if (text.trim()) out.push([text, style])
    s.start = s.pos
  }
  return out
}

describe("rego mode", () => {
  it("styles a rule head, keywords and input", () => {
    expect(tokens("allow if input.local")).toEqual([
      ["allow", "propertyName"],
      ["if", "keyword"],
      ["input", "attributeName"],
      [".", null],
      ["local", "variableName"],
    ])
  })

  it("styles calls, strings and comments inside a body", () => {
    expect(tokens('  msg := sprintf("%s denied", [input.image.ref]) # why')).toEqual([
      ["msg", "variableName"],
      [":", null],
      ["=", null],
      ["sprintf", "variableName.standard"],
      ["(", null],
      ['"%s denied"', "string"],
      [",", null],
      ["[", null],
      ["input", "attributeName"],
      [".", null],
      ["image", "variableName"],
      [".", null],
      ["ref", "variableName"],
      ["]", null],
      [")", null],
      ["# why", "comment"],
    ])
  })

  it("keeps raw strings and dotted built-ins whole", () => {
    expect(tokens("  regex.match(`^v[0-9]+$`, input.git.tagName)").slice(0, 3)).toEqual([
      ["regex.match", "variableName.standard"],
      ["(", null],
      ["`^v[0-9]+$`", "string"],
    ])
  })
})
