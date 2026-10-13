import { describe, expect, it } from "bun:test"
import { readdirSync, readFileSync } from "node:fs"
import { join } from "node:path"
import { renderToStaticMarkup } from "react-dom/server"

import type { CourseIcon as CourseIconName } from "@switchyard/kit/types"
import { brandColor, CourseIcon } from "../course-icon"

const COURSES = join(import.meta.dir, "../../../../../courses")

describe("CourseIcon", () => {
  it("draws every course's logo, as one filled path in the text colour", () => {
    const icons = readdirSync(COURSES).map((c) => /^icon: (\S+)$/m.exec(readFileSync(join(COURSES, c, "course.yaml"), "utf8"))?.[1])
    expect(icons.sort()).toEqual(["docker", "rust"])
    for (const icon of icons as CourseIconName[]) {
      const svg = renderToStaticMarkup(<CourseIcon icon={icon} />)
      expect(svg).toContain('viewBox="0 0 24 24"')
      expect(svg).toContain('fill="currentColor"')
      expect(svg).toMatch(/<path d="M[^"]{200,}"/)
    }
  })

  it("draws a logo in its brand's colour where asked, Docker's blue and Rust's orange, and in the text's elsewhere", () => {
    expect(brandColor("docker")).toBe("#2496ED")
    expect(brandColor("rust")).toBe("#F74C00")
    expect(renderToStaticMarkup(<CourseIcon icon="docker" brand />)).toContain('style="color:#2496ED"')
    expect(renderToStaticMarkup(<CourseIcon icon="rust" brand />)).toContain('style="color:#F74C00"')
    expect(renderToStaticMarkup(<CourseIcon icon="rust" />)).not.toContain("style=")
  })

  it("is decoration beside the course's title, unless it stands alone and needs a name", () => {
    expect(renderToStaticMarkup(<CourseIcon icon="rust" />)).toContain('aria-hidden="true"')
    const named = renderToStaticMarkup(<CourseIcon icon="docker" label />)
    expect(named).toContain('role="img"')
    expect(named).toContain("<title>Docker</title>")
    expect(named).not.toContain("aria-hidden")
  })
})
