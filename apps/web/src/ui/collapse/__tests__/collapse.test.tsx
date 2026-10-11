import { describe, expect, it } from "bun:test"
import { readFileSync } from "node:fs"
import { join } from "node:path"
import { renderToStaticMarkup } from "react-dom/server"

import { Collapse } from "../collapse"

describe("Collapse", () => {
  it("renders nothing inside until it first opens, and while closed is inert and invisible", () => {
    const html = renderToStaticMarkup(
      <Collapse open={false}>
        <p>Lessons</p>
      </Collapse>,
    )
    expect(html).not.toContain("Lessons")
    expect(html).toContain('inert=""')
    expect(html).toContain("invisible")
    expect(html).toContain("grid-rows-[0fr]")
    expect(html).toContain('data-state="closed"')
  })

  it("open, holds its content at full height, reachable", () => {
    const html = renderToStaticMarkup(
      <Collapse open>
        <p>Lessons</p>
      </Collapse>,
    )
    expect(html).toContain("<p>Lessons</p>")
    expect(html).toContain("grid-rows-[1fr]")
    expect(html).toContain('data-state="open"')
    expect(html).not.toContain("inert")
    expect(html).not.toContain("invisible")
  })

  it("keeps to its container's width when a line inside does not wrap", () => {
    // an auto column would widen to the longest truncated title and push the module counts out of view
    const html = renderToStaticMarkup(<Collapse open>x</Collapse>)
    expect(html).toContain("grid-cols-1")
    expect(html).toContain("min-w-0")
  })

  it("grows into place as it mounts only when asked to", () => {
    expect(
      renderToStaticMarkup(
        <Collapse open appear>
          x
        </Collapse>,
      ),
    ).toContain("animate-collapse-appear")
    expect(renderToStaticMarkup(<Collapse open>x</Collapse>)).not.toContain("animate-collapse-appear")
  })

  it("folds the gap of the column it sits in into its own height", () => {
    const html = renderToStaticMarkup(
      <Collapse open gap="1rem">
        x
      </Collapse>,
    )
    expect(html).toContain("margin-top:calc(-1 * 1rem)")
    expect(html).toContain("padding-top:1rem")
  })

  it("has the animations its classes name defined in the theme", () => {
    const css = readFileSync(join(import.meta.dir, "../../../index.css"), "utf8")
    expect(css).toMatch(/--animate-collapse-appear:\s*collapse-appear /)
    expect(css).toMatch(/@keyframes collapse-appear\s*\{/)
    expect(css).toMatch(/--animate-collapse-clip:\s*collapse-clip /)
    expect(css).toMatch(/@keyframes collapse-clip\s*\{/)
  })
})
