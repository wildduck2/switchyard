import { expect, test } from "bun:test"
import { renderToStaticMarkup } from "react-dom/server"

import type { StudyContext } from "../../context"
import { StudyPopupView } from "../study-popup-view"

const overview: StudyContext = { mode: "overview" }

test("collapsed shows a pill that opens the notes, not a dialog", () => {
  const html = renderToStaticMarkup(
    <StudyPopupView context={overview} collapsed onToggle={() => {}}>
      body
    </StudyPopupView>,
  )
  expect(html).toContain('aria-label="Open study notes"')
  expect(html).toContain("Study notes")
  expect(html).not.toContain('role="dialog"')
})

test("expanded is a labelled dialog with a drag handle, a collapse control, and the body", () => {
  const html = renderToStaticMarkup(
    <StudyPopupView context={overview} collapsed={false} onToggle={() => {}}>
      <p>hello body</p>
    </StudyPopupView>,
  )
  expect(html).toContain('role="dialog"')
  expect(html).toContain('aria-label="Study notes"')
  expect(html).toContain("data-drag-handle")
  expect(html).toContain('aria-label="Collapse study notes"')
  expect(html).toContain("hello body")
})

test("the title reflects the context", () => {
  const lesson: StudyContext = { mode: "lesson", course: "c", module: "m", lesson: "l", lessonKey: "c/m/l" }
  const course: StudyContext = { mode: "scope", course: "c" }
  const mod: StudyContext = { mode: "scope", course: "c", module: "m" }
  expect(renderToStaticMarkup(<StudyPopupView context={lesson} collapsed={false} onToggle={() => {}} />)).toContain("Lesson note")
  expect(renderToStaticMarkup(<StudyPopupView context={course} collapsed={false} onToggle={() => {}} />)).toContain("Course note")
  expect(renderToStaticMarkup(<StudyPopupView context={mod} collapsed={false} onToggle={() => {}} />)).toContain("Module note")
})
