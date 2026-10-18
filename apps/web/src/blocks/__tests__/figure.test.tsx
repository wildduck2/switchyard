import { describe, expect, it } from "bun:test"
import { renderToStaticMarkup } from "react-dom/server"
import { LessonFigure } from "../figure"

const figure = {
  width: 760,
  height: 250,
  alt: "A client sends a request to the daemon",
  light: "/assets/client.light.svg",
  dark: "/assets/client.dark.svg",
}

describe("lesson figures", () => {
  it("renders both app themes as images with intrinsic dimensions and accessible text", () => {
    const html = renderToStaticMarkup(<LessonFigure figure={figure} caption="The request path." />)
    expect(html).toContain("<figure")
    expect(html).toContain('src="/assets/client.light.svg"')
    expect(html).toContain('src="/assets/client.dark.svg"')
    expect(html.match(/width="760" height="250"/g)).toHaveLength(2)
    expect(html).toContain('alt="A client sends a request to the daemon"')
    expect(html).toContain('data-figure-theme="light"')
    expect(html).toContain('data-figure-theme="dark"')
    expect(html).toContain("<figcaption")
    expect(html).toContain("The request path.")
    expect(html).toContain('aria-label="Enlarge figure: A client sends a request to the daemon"')
  })

  it("keeps the scene's accessible description when there is no caption", () => {
    const html = renderToStaticMarkup(<LessonFigure figure={figure} />)
    expect(html).toContain('alt="A client sends a request to the daemon"')
    expect(html).not.toContain("<figcaption")
  })
})
