import { describe, expect, it } from "bun:test"
import { readdirSync, readFileSync } from "node:fs"
import { join } from "node:path"
import { renderToStaticMarkup } from "react-dom/server"

import type { CourseIcon as CourseIconName } from "@switchyard/kit/types"
import { CourseIcon } from "../course-icon"

const COURSES = join(import.meta.dir, "../../../../../courses")

describe("CourseIcon", () => {
  it("draws every course's logo, as one filled path in the text colour", () => {
    const icons = readdirSync(COURSES).map((c) => /^icon: (\S+)$/m.exec(readFileSync(join(COURSES, c, "course.yaml"), "utf8"))?.[1])
    expect(icons.sort()).toEqual([
      "c",
      "code",
      "docker",
      "git",
      "kafka",
      "kubernetes",
      "linux",
      "nginx",
      "postgresql",
      "redis",
      "rust",
      "rust",
      "system-design",
      "typescript",
    ])
    for (const icon of icons as CourseIconName[]) {
      const svg = renderToStaticMarkup(<CourseIcon icon={icon} />)
      expect(svg).toContain('viewBox="0 0 24 24"')
      expect(svg).toContain('fill="currentColor"')
      expect(svg).toMatch(/<path d="M[^"]{200,}"/)
    }
  })

  it("draws a logo in its brand's colour where asked, and in the text's elsewhere", () => {
    expect(renderToStaticMarkup(<CourseIcon icon="docker" brand />)).toContain('style="color:#2496ED"')
    expect(renderToStaticMarkup(<CourseIcon icon="rust" brand />)).toContain('style="color:#F74C00"')
    expect(renderToStaticMarkup(<CourseIcon icon="kubernetes" brand />)).toContain('style="color:#326CE5"')
    expect(renderToStaticMarkup(<CourseIcon icon="linux" brand />)).toContain('style="color:#FCC624"')
    expect(renderToStaticMarkup(<CourseIcon icon="git" brand />)).toContain('style="color:#F03C2E"')
    expect(renderToStaticMarkup(<CourseIcon icon="redis" brand />)).toContain('style="color:#FF4438"')
    expect(renderToStaticMarkup(<CourseIcon icon="kafka" brand />)).toContain('style="color:#7B8CA6"')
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
