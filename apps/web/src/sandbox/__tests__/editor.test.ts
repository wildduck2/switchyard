import { describe, expect, it } from "bun:test"

import { createEditorStore, editorUrl } from "../editor"

const E = { port: 8090, token: "t0K3n_-".repeat(5).slice(0, 32) }

describe("editorUrl", () => {
  it("puts the token first in the path, then the folder and VS Code's skipped welcome in the query", () => {
    const u = new URL(editorUrl(E, "/root/lab/editor_tour"))
    expect(u.origin).toBe("http://127.0.0.1:8090")
    expect(u.pathname).toBe(`/${E.token}/`)
    expect(u.searchParams.get("folder")).toBe("/root/lab/editor_tour")
    expect(JSON.parse(u.searchParams.get("payload") ?? "")).toEqual([["skipWelcome", "true"]])
    // never VS Code's own ?tkn=, which trades the token for a cookie a frame on another site is not sent
    expect(u.searchParams.has("tkn")).toBe(false)
  })

  it("leaves the folder to VS Code when given none", () => {
    expect(new URL(editorUrl(E)).searchParams.has("folder")).toBe(false)
  })

  it("is a new address when a recreate gives the editor a new token", () => {
    expect(editorUrl({ ...E, token: "a".repeat(32) }, "/root/lab")).not.toBe(editorUrl(E, "/root/lab"))
  })
})

describe("the editor store", () => {
  it("makes the frame on first use, and keeps it behind the terminals after", () => {
    const s = createEditorStore()
    expect(s.get()).toEqual({ shown: false, opened: false })
    s.show()
    expect(s.get()).toEqual({ shown: true, opened: true })
    s.hide()
    expect(s.get()).toEqual({ shown: false, opened: true })
  })

  it("keeps its folder when shown without one, and moves to a new one", () => {
    const s = createEditorStore()
    s.show("/root/lab/a")
    s.hide()
    s.show()
    expect(s.get().folder).toBe("/root/lab/a")
    s.show("/root/lab/b")
    expect(s.get()).toEqual({ shown: true, opened: true, folder: "/root/lab/b" })
  })

  it("tells its listeners of each change, and only of a change", () => {
    const s = createEditorStore()
    let calls = 0
    const off = s.subscribe(() => calls++)
    s.hide()
    s.show()
    s.show()
    s.show("/root/lab/a")
    s.hide()
    s.hide()
    expect(calls).toBe(3)
    off()
    s.show()
    expect(calls).toBe(3)
  })
})
