import { expect, test } from "bun:test"
import { renderToStaticMarkup } from "react-dom/server"

import { StudyPopupView } from "../study-popup-view"

test("collapsed shows a pill that opens the notes, not a dialog", () => {
  const html = renderToStaticMarkup(
    <StudyPopupView collapsed onToggle={() => {}}>
      body
    </StudyPopupView>,
  )
  expect(html).toContain('aria-label="Open study notes"')
  expect(html).toContain("Study notes")
  expect(html).not.toContain('role="dialog"')
})

test("expanded is a labelled dialog with a drag handle, a collapse control, and the body", () => {
  const html = renderToStaticMarkup(
    <StudyPopupView collapsed={false} onToggle={() => {}}>
      <p>hello body</p>
    </StudyPopupView>,
  )
  expect(html).toContain('role="dialog"')
  expect(html).toContain('aria-label="Study notes"')
  expect(html).toContain("data-drag-handle")
  expect(html).toContain('aria-label="Collapse study notes"')
  expect(html).toContain("hello body")
})

test("expanded shows the three section tabs, exactly one selected", () => {
  const html = renderToStaticMarkup(<StudyPopupView collapsed={false} onToggle={() => {}} tab="bookmarks" />)
  expect(html).toContain('role="tablist"')
  for (const label of ["Notes", "Highlights", "Bookmarks"]) expect(html).toContain(label)
  expect(html.match(/aria-selected="true"/g)).toHaveLength(1)
  expect(html.match(/aria-selected="false"/g)).toHaveLength(2)
})
