import { describe, expect, it } from "bun:test"
import { renderToStaticMarkup } from "react-dom/server"

import { CourseFacts, LevelBadge, levelFill, levelSpan } from "../course-facts"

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

describe("levelSpan", () => {
  it("runs from the first level a course names to the last, through the ones between", () => {
    expect(levelSpan("Beginner to advanced")).toEqual(["beginner", "intermediate", "advanced"])
    expect(levelSpan("Intermediate to advanced")).toEqual(["intermediate", "advanced"])
  })

  it("is one level when a course names one", () => {
    expect(levelSpan("Advanced")).toEqual(["advanced"])
  })

  it("is empty for a level nobody planned for", () => {
    expect(levelSpan("for the curious")).toEqual([])
  })
})

describe("levelFill", () => {
  it("fades through every level in the span, in order", () => {
    const fill = levelFill("Beginner to advanced")
    expect(fill?.backgroundImage).toContain("--success")
    expect(fill?.backgroundImage).toContain("--warning")
    expect(fill?.backgroundImage).toContain("--destructive")
    expect(fill?.backgroundImage).toMatch(/0%.*50%.*100%/)
    // the border takes the colour of the level you can join at
    expect(fill?.borderColor).toContain("--success")
  })

  it("is one flat colour when the span is one level", () => {
    const fill = levelFill("Advanced")
    expect(fill?.backgroundImage).toMatch(/0%.*100%/)
    expect(fill?.backgroundImage).not.toContain("--success")
    expect(fill?.backgroundImage).not.toContain("--warning")
  })

  it("leaves an unplanned level with no colour of its own", () => {
    expect(levelFill("for the curious")).toBeUndefined()
  })
})

describe("LevelBadge", () => {
  it("shows the level as written, over its gradient", () => {
    const html = renderToStaticMarkup(<LevelBadge level="Beginner to advanced" />)
    expect(badges(html)).toEqual(["Beginner to advanced"])
    expect(html).toContain("linear-gradient")
  })

  it("has no gradient to show for a level it does not know", () => {
    const html = renderToStaticMarkup(<LevelBadge level="for the curious" />)
    expect(badges(html)).toEqual(["for the curious"])
    expect(html).not.toContain("linear-gradient")
  })
})
