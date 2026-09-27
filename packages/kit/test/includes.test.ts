import { describe, expect, it } from "bun:test"

import { expandIncludes } from "../src/compiler"

describe("expandIncludes", () => {
  const files: Record<string, string> = {
    "m/shared/a.sh": "echo a\n\necho b\n",
    "m/shared/outer.sh": "@include inner.sh\necho outer",
    "m/shared/inner.sh": "echo inner",
  }
  const read = (p: string) => {
    if (!(p in files)) throw new Error("missing")
    return files[p]
  }
  it("indents included lines and keeps blank lines empty", () => {
    expect(expandIncludes("setup: |\n  @include shared/a.sh\n  echo c", "m/x.md", read)).toBe("setup: |\n  echo a\n\n  echo b\n  echo c")
  })
  it("resolves nested includes relative to the including file", () => {
    expect(expandIncludes("@include shared/outer.sh", "m/x.md", read)).toBe("echo inner\necho outer")
  })
  it("rejects missing files and paths outside the folder", () => {
    expect(() => expandIncludes("  @include shared/nope.sh", "m/x.md", read)).toThrow(/x.md:1: @include "shared\/nope.sh": file not found/)
    expect(() => expandIncludes("@include ../y.sh", "m/x.md", read)).toThrow(/inside the lesson's folder/)
  })
  it("leaves text without directives alone", () => {
    expect(expandIncludes("a @include b", "m/x.md", read)).toBe("a @include b")
  })
})
