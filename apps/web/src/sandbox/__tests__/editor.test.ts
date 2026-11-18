import { describe, expect, it } from "bun:test"

import { DEFAULT_RUNNER_URL } from "@switchyard/kit/protocol"

import { memoryStore } from "@/lib/__tests__/memory-store"
import { createEditorStore, editorTarget, editorUrl } from "../editor"

const E = { port: 8090, token: "t0K3n_-".repeat(5).slice(0, 32) }
const LAN = "http://192.168.1.28:4839"

describe("editorTarget", () => {
  it("opens a path with an extension as a file, on top of whatever folder the editor has", () => {
    expect(editorTarget("/home/learner/lab/interview/08-typeahead/app.tsx")).toEqual({
      file: "/home/learner/lab/interview/08-typeahead/app.tsx",
    })
  })

  it("opens a path with no extension as a folder", () => {
    expect(editorTarget("/home/learner/lab/interview")).toEqual({ folder: "/home/learner/lab/interview" })
  })

  it("opens a path ending in a slash as a folder, whatever its name looks like", () => {
    // a folder may well have a dot in its name, so the slash is how a link says which it meant
    expect(editorTarget("/home/learner/lab/my.app/")).toEqual({ folder: "/home/learner/lab/my.app" })
    expect(editorTarget("/home/learner/lab/interview///")).toEqual({ folder: "/home/learner/lab/interview" })
  })

  it("keeps a dotfile a file", () => {
    expect(editorTarget("/home/learner/lab/.bashrc")).toEqual({ file: "/home/learner/lab/.bashrc" })
  })
})

describe("editorUrl", () => {
  it("is on the runner, the token first in the path, then the folder and VS Code's skipped welcome in the query", () => {
    const u = new URL(editorUrl(LAN, E, "/root/lab/editor_tour"))
    expect(u.origin).toBe(LAN)
    expect(u.pathname).toBe(`/${E.token}/`)
    expect(u.searchParams.get("folder")).toBe("/root/lab/editor_tour")
    expect(JSON.parse(u.searchParams.get("payload") ?? "")).toEqual([["skipWelcome", "true"]])
    // never VS Code's own ?tkn=, which trades the token for a cookie a frame on another site is not sent
    expect(u.searchParams.has("tkn")).toBe(false)
  })

  it("is on the runner on one machine too, never on the editor's own port", () => {
    expect(new URL(editorUrl(DEFAULT_RUNNER_URL, E)).origin).toBe(DEFAULT_RUNNER_URL)
  })

  it("leaves the folder to VS Code when given none", () => {
    expect(new URL(editorUrl(LAN, E)).searchParams.has("folder")).toBe(false)
  })

  it("is a new address when a recreate gives the editor a new token", () => {
    expect(editorUrl(LAN, { ...E, token: "a".repeat(32) }, "/root/lab")).not.toBe(editorUrl(LAN, E, "/root/lab"))
  })

  it("opens a file on top of the folder, as a URI whose authority is the editor's own", () => {
    const u = new URL(editorUrl(LAN, E, "/home/learner/lab/app", "/home/learner/lab/app/src/main.tsx"))
    expect(u.searchParams.get("folder")).toBe("/home/learner/lab/app")
    expect(JSON.parse(u.searchParams.get("payload") ?? "")).toEqual([
      ["skipWelcome", "true"],
      ["openFile", "vscode-remote://192.168.1.28:4839/home/learner/lab/app/src/main.tsx"],
    ])
  })

  it("opens a file given no folder, for a link that names only the file", () => {
    const u = new URL(editorUrl(LAN, E, undefined, "/home/learner/lab/app/src/main.tsx"))
    expect(u.searchParams.has("folder")).toBe(false)
    expect(JSON.parse(u.searchParams.get("payload") ?? "")).toContainEqual(["openFile", "vscode-remote://192.168.1.28:4839/home/learner/lab/app/src/main.tsx"])
  })

  it("asks for no file when given none, so VS Code opens the tabs it had", () => {
    expect(JSON.parse(new URL(editorUrl(LAN, E, "/root/lab")).searchParams.get("payload") ?? "")).toEqual([["skipWelcome", "true"]])
  })
})

describe("the editor store, on files", () => {
  it("moves to a file, and keeps the one it has when given none", () => {
    const s = createEditorStore(memoryStore())
    s.show("/root/lab", "/root/lab/a.ts")
    expect(s.get().file).toBe("/root/lab/a.ts")
    s.show()
    expect(s.get().file).toBe("/root/lab/a.ts")
    s.show(undefined, "/root/lab/b.ts")
    expect(s.get().file).toBe("/root/lab/b.ts")
  })

  it("keeps the file a reload opens on", () => {
    const kept = memoryStore()
    createEditorStore(kept).show("/root/lab", "/root/lab/a.ts")
    expect(createEditorStore(kept).get().file).toBe("/root/lab/a.ts")
  })
})

describe("the editor store", () => {
  it("makes the frame on first use, and keeps it behind the terminals after", () => {
    const s = createEditorStore(memoryStore())
    expect(s.get()).toEqual({ shown: false, opened: false })
    s.show()
    expect(s.get()).toEqual({ shown: true, opened: true })
    s.hide()
    expect(s.get()).toEqual({ shown: false, opened: true })
  })

  it("keeps its folder when shown without one, and moves to a new one", () => {
    const s = createEditorStore(memoryStore())
    s.show("/root/lab/a")
    s.hide()
    s.show()
    expect(s.get().folder).toBe("/root/lab/a")
    s.show("/root/lab/b")
    expect(s.get()).toEqual({ shown: true, opened: true, folder: "/root/lab/b" })
  })

  it("opens on the terminal after a reload even when the editor was showing, and keeps its folder and file for when it is picked", () => {
    const kept = memoryStore()
    createEditorStore(kept).show("/root/lab/a", "/root/lab/a/x.ts")
    const after = createEditorStore(kept)
    expect(after.get()).toEqual({ shown: false, opened: false, folder: "/root/lab/a", file: "/root/lab/a/x.ts" })
    after.show()
    expect(after.get()).toEqual({ shown: true, opened: true, folder: "/root/lab/a", file: "/root/lab/a/x.ts" })
  })

  it("opens on the terminal after a reload when a terminal was showing, and makes the frame only when asked, on the folder it had", () => {
    const kept = memoryStore()
    const before = createEditorStore(kept)
    before.show("/root/lab/a")
    before.hide()
    const after = createEditorStore(kept)
    expect(after.get()).toEqual({ shown: false, opened: false, folder: "/root/lab/a" })
    after.show()
    expect(after.get()).toEqual({ shown: true, opened: true, folder: "/root/lab/a" })
  })

  it("starts on the terminal when what was kept does not read as a view", () => {
    for (const bad of ["{oops", "null", JSON.stringify({ shown: "yes", folder: 3 })]) {
      const kept = memoryStore()
      kept.map.set("switchyard.editor", bad)
      expect(createEditorStore(kept).get()).toEqual({ shown: false, opened: false })
    }
  })

  it("tells its listeners of each change, and only of a change", () => {
    const s = createEditorStore(memoryStore())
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
