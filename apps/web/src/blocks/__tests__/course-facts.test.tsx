import { describe, expect, it } from "bun:test"
import { renderToStaticMarkup } from "react-dom/server"

import { CourseFacts } from "../course-facts"

/** each badge's text, in order */
const badges = (html: string) => [...html.matchAll(/data-slot="badge"[^>]*>(?:<svg[\s\S]*?<\/svg>)?([^<]*)</g)].map((m) => m[1])

describe("CourseFacts", () => {
  it("shows a course's facts as a list of badges, one each, each with its icon", () => {
    const html = renderToStaticMarkup(
      <CourseFacts level="Beginner to advanced" modules={31} lessons="240 lessons" hours={138} sandbox="Linux with Docker and Docker course tools" />,
    )
    expect(html).toMatch(/^<ul aria-label="About this course"/)
    expect(badges(html)).toEqual(["Beginner to advanced", "31 modules", "240 lessons", "~138 h", "Linux with Docker and Docker course tools"])
    expect(html.match(/<svg/g)).toHaveLength(5)
  })

  it("says one module in the singular, and an hour at the least", () => {
    const html = renderToStaticMarkup(<CourseFacts level="Beginner" modules={1} lessons="1 lesson" hours={0} sandbox="Linux" />)
    expect(badges(html)).toEqual(["Beginner", "1 module", "1 lesson", "~1 h", "Linux"])
  })
})
