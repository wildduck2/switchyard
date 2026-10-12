import { describe, expect, it } from "bun:test"

import { initialTheme, otherTheme } from "../theme"

describe("the theme", () => {
  it("starts as the saved choice, or as the system's when nothing is saved", () => {
    expect(initialTheme("dark", false)).toBe("dark")
    expect(initialTheme("light", true)).toBe("light")
    expect(initialTheme(null, true)).toBe("dark")
    expect(initialTheme(null, false)).toBe("light")
    // anything else saved, such as an old "system", counts as no choice
    expect(initialTheme("system", true)).toBe("dark")
  })

  it("has two states, so a click goes to the other one and a second click comes back", () => {
    expect(otherTheme("light")).toBe("dark")
    expect(otherTheme("dark")).toBe("light")
    expect(otherTheme(otherTheme("light"))).toBe("light")
  })
})
