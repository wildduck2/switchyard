import { describe, expect, it } from "bun:test"

import { editorUrl } from "../editor"

describe("editorUrl", () => {
  it("points at 127.0.0.1 with the token", () => {
    expect(editorUrl({ port: 8090, token: "abc" })).toBe("http://127.0.0.1:8090/?tkn=abc")
  })
  it("opens a folder", () => {
    expect(editorUrl({ port: 5555, token: "abc" }, "/root/lab/minigrep")).toBe("http://127.0.0.1:5555/?tkn=abc&folder=%2Froot%2Flab%2Fminigrep")
  })
})
