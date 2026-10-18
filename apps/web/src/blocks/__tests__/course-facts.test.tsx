import { describe, expect, it } from "bun:test"
import { renderToStaticMarkup } from "react-dom/server"

import { CourseFacts, LevelBadge, levelTone } from "../course-facts"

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

describe("LevelBadge", () => {
  it("tints a level by where you can join it", () => {
    expect(levelTone("Beginner to advanced")).toBe(levelTone("beginner"))
    expect(levelTone("Advanced")).not.toBe(levelTone("Beginner to advanced"))
    expect(levelTone("Intermediate to advanced")).not.toBe(levelTone("Advanced"))
    // a level nobody planned for still gets a badge, in no colour at all
    expect(levelTone("for the curious")).toContain("muted")
  })

  it("shows the level as written", () => {
    expect(badges(renderToStaticMarkup(<LevelBadge level="Beginner to advanced" />))).toEqual(["Beginner to advanced"])
  })
})
