import { expect, test } from "bun:test"
import { renderToStaticMarkup } from "react-dom/server"

import { StudyToolbar } from "../toolbar"

const LABELS = ["Bold", "Italic", "Underline", "Strikethrough", "Inline code", "Spoiler", "Heading", "Bullet list", "Numbered list", "Quote"]

test("the toolbar renders a labelled button for each command", () => {
  const html = renderToStaticMarkup(<StudyToolbar editor={null} />)
  for (const label of LABELS) expect(html).toContain(`aria-label="${label}"`)
})

test("it is a toolbar landmark", () => {
  const html = renderToStaticMarkup(<StudyToolbar editor={null} />)
  expect(html).toContain('role="toolbar"')
})

test("every button is disabled and unpressed when there is no editor", () => {
  const html = renderToStaticMarkup(<StudyToolbar editor={null} />)
  expect(html).toContain("disabled")
  expect(html).not.toContain('aria-pressed="true"')
})
