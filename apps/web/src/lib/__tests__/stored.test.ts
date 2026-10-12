import { afterEach, describe, expect, it } from "bun:test"

import { browserStore, objectsOnly, readJson, writeJson } from "../stored"
import { memoryStore } from "./memory-store"

describe("readJson and writeJson", () => {
  it("read back what was written", () => {
    const s = memoryStore()
    writeJson("k", { shown: true, folder: "/root/lab/a" }, s)
    expect(readJson("k", s)).toEqual({ shown: true, folder: "/root/lab/a" })
  })

  it("read nothing for a key never written, or a value that does not parse", () => {
    const s = memoryStore()
    expect(readJson("k", s)).toBeUndefined()
    s.map.set("k", "{oops")
    expect(readJson("k", s)).toBeUndefined()
  })
})

describe("the browser's store", () => {
  const real = Object.getOwnPropertyDescriptor(globalThis, "localStorage")
  afterEach(() => {
    if (real) Object.defineProperty(globalThis, "localStorage", real)
    else Reflect.deleteProperty(globalThis, "localStorage")
  })

  it("is localStorage", () => {
    const s = memoryStore()
    Object.defineProperty(globalThis, "localStorage", { value: s, configurable: true })
    browserStore.setItem("k", "v")
    expect(s.map.get("k")).toBe("v")
    expect(browserStore.getItem("k")).toBe("v")
  })

  it("reads as empty and keeps nothing, without throwing, when the browser refuses storage", () => {
    const s = memoryStore()
    s.refuse = true
    Object.defineProperty(globalThis, "localStorage", { value: s, configurable: true })
    expect(() => browserStore.setItem("k", "v")).not.toThrow()
    expect(browserStore.getItem("k")).toBeNull()
  })
})

describe("objectsOnly", () => {
  // react-resizable-panels parses what it reads as it renders, and throws on anything but an object
  it("passes an object through, and reads anything else as nothing", () => {
    const s = memoryStore()
    const layouts = objectsOnly(s)
    layouts.setItem("k", JSON.stringify({ content: 62, terminal: 38 }))
    expect(JSON.parse(layouts.getItem("k") ?? "")).toEqual({ content: 62, terminal: 38 })
    for (const bad of ["{oops", "null", "[1,2]", "7", '"x"']) {
      s.map.set("k", bad)
      expect(layouts.getItem("k")).toBeNull()
    }
  })
})
