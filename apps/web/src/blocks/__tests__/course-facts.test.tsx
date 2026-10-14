import { describe, expect, it } from "bun:test"
import { renderToStaticMarkup } from "react-dom/server"

import { CourseFacts } from "../course-facts"

/** each badge's text, in order */
const badges = (html: string) => [...html.matchAll(/data-slot="badge"[^>]*>([^<]*)</g)].map((m) => m[1])

describe("CourseFacts", () => {
  it("shows a course's lessons and hours as two plain badges", () => {
    const html = renderToStaticMarkup(<CourseFacts lessons="240 lessons" hours={138} />)
    expect(html).toMatch(/^<ul aria-label="About this course"/)
    expect(badges(html)).toEqual(["240 lessons", "~138 h"])
    expect(html).not.toContain("<svg")
  })

  it("says an hour at the least", () => {
    expect(badges(renderToStaticMarkup(<CourseFacts lessons="1 lesson" hours={0} />))).toEqual(["1 lesson", "~1 h"])
  })
})
