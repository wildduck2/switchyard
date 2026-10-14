import { describe, expect, it } from "bun:test"

import { createTerminalFocus } from "../terminal-focus"

describe("the terminal the learner asked to type in", () => {
  it("takes the focus once, and only the terminal asked for", () => {
    const f = createTerminalFocus()
    expect(f.take("node1")).toBe(false)
    f.ask("node2")
    expect(f.take("node1")).toBe(false)
    expect(f.take("node2")).toBe(true)
    // a view made again later, after a reset say, leaves the focus where it is
    expect(f.take("node2")).toBe(false)
  })

  it("is the one asked for last", () => {
    const f = createTerminalFocus()
    f.ask("node1")
    f.ask("node2")
    expect(f.take("node1")).toBe(false)
    expect(f.take("node2")).toBe(true)
  })

  it("is told to the views on every ask, the same terminal asked for twice too", () => {
    const f = createTerminalFocus()
    let heard = 0
    const stop = f.subscribe(() => heard++)
    const before = f.asked()
    f.ask("node1")
    f.ask("node1")
    expect(heard).toBe(2)
    expect(f.asked()).toBe(before + 2)
    stop()
    f.ask("node1")
    expect(heard).toBe(2)
  })
})
