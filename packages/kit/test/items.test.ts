import { describe, expect, it } from "bun:test"

import { compileTask } from "../src/compiler/items"

const task = (check: Record<string, unknown>, extra: Record<string, unknown> = {}) =>
  compileTask({ id: "t", title: "T", goal: "G", checks: [{ name: "c", run: "true", ...check }], ...extra }, "lesson.md", 1)

describe("check timeout", () => {
  it("keeps a whole number of seconds from 1 to 300", () => {
    expect(task({ timeout: 120 }).checks[0].timeout).toBe(120)
    expect(task({ timeout: 1 }).checks[0].timeout).toBe(1)
    expect(task({ timeout: 300 }).checks[0].timeout).toBe(300)
  })
  it("leaves it out when the check does not set it", () => {
    expect(task({}).checks[0].timeout).toBeUndefined()
  })
  for (const bad of [0, 301, 1.5, "60", -5])
    it(`refuses ${JSON.stringify(bad)}`, () => {
      expect(() => task({ timeout: bad })).toThrow('check "c": "timeout" must be a whole number of seconds from 1 to 300')
    })
})

describe("task folder", () => {
  it("keeps an absolute path", () => {
    expect(task({}, { folder: "/root/lab/minigrep" }).folder).toBe("/root/lab/minigrep")
  })
  for (const bad of ["lab/minigrep", "/root/lab/../etc", ""])
    it(`refuses ${JSON.stringify(bad)}`, () => {
      expect(() => task({}, { folder: bad })).toThrow('"folder" must be an absolute path without ".."')
    })
})
