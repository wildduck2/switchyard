import { describe, expect, it } from "bun:test"

import { XTERM_OPTIONS } from "../terminal-options"

describe("the terminal's look", () => {
  it("draws the caret as a terminal app does: a block one line of text high, not a padded row", () => {
    expect(XTERM_OPTIONS.cursorStyle).toBe("block")
    // xterm's block fills the whole row, so any line height above 1 makes it taller than the text
    expect(XTERM_OPTIONS.lineHeight).toBe(1)
  })
})
