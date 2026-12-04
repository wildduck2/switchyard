import { createContext, useContext } from "react"

import type { MarkAnchor } from "./mark-plugin"

/**
 * The current lesson's highlight anchors, read by the prose Markdown renderer so it can paint them.
 * Empty everywhere by default, so Markdown outside a lesson (and a lesson with no highlights) adds
 * no rehype pass at all.
 */
export const StudyHighlightsContext = createContext<MarkAnchor[]>([])
export const useStudyHighlights = () => useContext(StudyHighlightsContext)
