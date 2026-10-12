import { describe, expect, it } from "bun:test"
import { renderToStaticMarkup } from "react-dom/server"

import { FailedState, phaseTone, StateBadge } from "../state-badge"

describe("StateBadge", () => {
  it("spins while the state moves, and says it in words", () => {
    const html = renderToStaticMarkup(<StateBadge tone="busy">Starting sandbox</StateBadge>)
    expect(html).toContain("animate-spin")
    expect(html).toContain("Starting sandbox")
  })

  it("holds still with a dot once the state settles, in its tone's colour", () => {
    const ok = renderToStaticMarkup(<StateBadge tone="ok">Ready</StateBadge>)
    expect(ok).not.toContain("animate-spin")
    expect(ok).toContain("bg-success")
    expect(renderToStaticMarkup(<StateBadge tone="bad">Failed</StateBadge>)).toContain("text-destructive")
  })
})

describe("FailedState", () => {
  it("says it failed in a badge, and why beside it in the error colour", () => {
    const html = renderToStaticMarkup(<FailedState reason="exit 1: apt could not fetch" />)
    expect(html).toMatch(/data-slot="badge"[^>]*>.*Failed<\/span>/)
    expect(html).toMatch(/<span class="[^"]*text-destructive[^"]*">exit 1: apt could not fetch<\/span>$/)
  })
})

describe("phaseTone", () => {
  it("reads a node's phase as a tone", () => {
    expect(phaseTone("ready")).toBe("ok")
    expect(phaseTone("error")).toBe("bad")
    expect(phaseTone("stopped")).toBe("off")
    for (const phase of ["starting", "building", "resetting"] as const) expect(phaseTone(phase)).toBe("busy")
  })
})
