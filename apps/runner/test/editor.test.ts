import { describe, expect, it } from "bun:test"
import net from "node:net"

import { editorHostPort, freePort, newEditorToken, portFree } from "../src/editor"

describe("editor port", () => {
  it("keeps the profile's port when it is free", async () => {
    expect(
      await editorHostPort(
        8090,
        async () => true,
        async () => 5555,
      ),
    ).toBe(8090)
  })
  it("picks another port when the profile's is busy", async () => {
    expect(
      await editorHostPort(
        8090,
        async () => false,
        async () => 5555,
      ),
    ).toBe(5555)
  })
  it("finds a port that is really free, and sees a busy one", async () => {
    const p = await freePort()
    expect(p).toBeGreaterThan(0)
    expect(await portFree(p)).toBe(true)
    const s = net.createServer().listen(p, "127.0.0.1")
    await new Promise((r) => s.once("listening", r))
    expect(await portFree(p)).toBe(false)
    expect(await editorHostPort(p)).not.toBe(p)
    s.close()
  })
})

describe("editor token", () => {
  it("is 32 URL-safe characters, new every time", () => {
    const a = newEditorToken()
    expect(a).toMatch(/^[A-Za-z0-9_-]{32}$/)
    expect(newEditorToken()).not.toBe(a)
  })
})
