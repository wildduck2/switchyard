import { MessageSquarePlus, Trash2 } from "lucide-react"
import type { RefObject } from "react"
import * as React from "react"

import { cn } from "@/lib/utils"
import { type Highlight, study, useStudy } from "../store"
import { createAnchor, type QuoteAnchor } from "./anchor"
import { buildRuns, type TreeAdapter } from "./block-runs"
import { INLINE, SKIP } from "./mark-plugin"

/** the four highlighter colours, shown as swatches; the value is stored and drives the mark class */
export const COLORS: { color: string; label: string; swatch: string }[] = [
  { color: "yellow", label: "Yellow", swatch: "bg-yellow-300" },
  { color: "green", label: "Green", swatch: "bg-green-300" },
  { color: "blue", label: "Blue", swatch: "bg-blue-300" },
  { color: "pink", label: "Pink", swatch: "bg-pink-300" },
]

// read the live DOM with the same run logic the painter uses, so a captured quote is always re-findable
const dom: TreeAdapter<Element, Text> = {
  isText: (n): n is Text => n.nodeType === Node.TEXT_NODE,
  value: (t) => t.data,
  tagName: (n) => n.tagName.toLowerCase(),
  children: (n) => Array.from(n.childNodes).filter((c) => c.nodeType === Node.ELEMENT_NODE || c.nodeType === Node.TEXT_NODE) as (Element | Text)[],
}

/** the nearest block-level ancestor of a node (a paragraph, list item, heading, cell...), within the container */
function blockOf(node: Node | null, container: Element): Element | null {
  let el = node && node.nodeType === Node.ELEMENT_NODE ? (node as Element) : (node?.parentElement ?? null)
  while (el && container.contains(el)) {
    if (!INLINE.has(el.tagName.toLowerCase())) return el
    el = el.parentElement
  }
  return null
}

/** the first / last descendant text node of a node, used to resolve a selection boundary that lands on an element */
function edgeText(node: Node | null, last: boolean): Text | null {
  if (!node) return null
  if (node.nodeType === Node.TEXT_NODE) return node as Text
  const kids = node.childNodes
  for (let i = 0; i < kids.length; i++) {
    const found = edgeText(kids[last ? kids.length - 1 - i : i], last)
    if (found) return found
  }
  return null
}

interface Pending {
  anchor: QuoteAnchor
  rect: DOMRect
}

/**
 * Read the current selection as a text-quote anchor scoped to the block it starts in. The selection
 * may cross bold, links and other inline text; a selection that runs past the block's end is clamped
 * to the block, and one inside code or outside the lesson's prose is declined.
 */
function readSelection(container: Element): Pending | null {
  const sel = window.getSelection()
  if (!sel || sel.isCollapsed || sel.rangeCount === 0) return null
  const range = sel.getRangeAt(0)
  const block = blockOf(range.startContainer, container)
  if (!block?.closest("div.prose-lesson")) return null
  // Code is never highlightable. The painter skips pre/code, so a selection starting inside a code
  // block or other non-prose figure would store a highlight that never paints: a silent orphan.
  if (block.closest("pre, .not-prose")) return null

  const runs = buildRuns(block, dom, INLINE, SKIP)
  const startNode =
    range.startContainer.nodeType === Node.TEXT_NODE ? (range.startContainer as Text) : edgeText(range.startContainer.childNodes[range.startOffset], false)
  const run = runs.find((r) => r.segs.some((s) => s.node === startNode))
  if (!run || !startNode) return null

  const startSeg = run.segs.find((s) => s.node === startNode)
  if (!startSeg) return null
  const start = startSeg.start + (range.startContainer === startNode ? range.startOffset : 0)

  const endNode =
    range.endContainer.nodeType === Node.TEXT_NODE ? (range.endContainer as Text) : edgeText(range.endContainer.childNodes[range.endOffset - 1], true)
  const endSeg = endNode ? run.segs.find((s) => s.node === endNode) : undefined
  const end = endSeg
    ? endSeg.start + (range.endContainer === endNode ? range.endOffset : (endNode?.data.length ?? 0))
    : endNode && block.contains(endNode)
      ? // the selection ends inside this block but in a skipped region (an inline code chip): clamp to
        // the end of the last run segment before it, not to the whole block
        run.segs.reduce(
          (e, s) => (s.node.compareDocumentPosition(endNode) & Node.DOCUMENT_POSITION_FOLLOWING ? Math.max(e, s.start + s.node.data.length) : e),
          0,
        )
      : // the selection runs past this block into a later one (or into code at the block's end): clamp to the block's end
        run.text.length
  if (end <= start) return null

  return { anchor: createAnchor(run.text, start, end), rect: range.getBoundingClientRect() }
}

/** a floating box above (or below) a target rect, centred and kept on screen */
function floatStyle(rect: DOMRect, width: number, below = false): React.CSSProperties {
  const left = Math.min(Math.max(rect.left + rect.width / 2, width / 2 + 8), window.innerWidth - width / 2 - 8)
  const top = below ? Math.min(rect.bottom + 8, window.innerHeight - 8) : Math.max(rect.top - 48, 8)
  return { left, top }
}

function Swatches({ active, onPick }: { active?: string; onPick: (color: string) => void }) {
  return (
    <>
      {COLORS.map((c) => (
        <button
          key={c.color}
          type="button"
          aria-label={`Highlight ${c.label}`}
          onMouseDown={(e) => e.preventDefault()}
          onClick={() => onPick(c.color)}
          className={cn(
            "size-5 rounded-full ring-1 ring-black/10 transition-transform hover:scale-110 dark:ring-white/20",
            c.swatch,
            active === c.color && "ring-2 ring-foreground ring-offset-1 ring-offset-popover",
          )}
        />
      ))}
    </>
  )
}

type Mode =
  | { kind: "create"; anchor: QuoteAnchor; rect: DOMRect }
  // pinned: opened by a click, so it stays until Escape or an outside press; an unpinned (hovered) menu
  // closes when the pointer leaves. focusNote: put the cursor straight in the comment box on open.
  | { kind: "edit"; id: string; rect: DOMRect; pinned?: boolean; focusNote?: boolean }
  | null

const NONE: Highlight[] = []

// hovering a mark opens its menu after a short intent delay, and leaving it closes after a short grace,
// so sweeping the pointer across the prose does not flash menus and crossing the gap to the menu is forgiven
const HOVER_OPEN_MS = 120
const HOVER_CLOSE_MS = 240

/**
 * The lesson's highlight layer: a colour toolbar over a fresh selection to paint a highlight, and a
 * small editor over an existing mark to recolour it, comment on it, or remove it. Mounted once per
 * lesson page, scoped to the article it is given.
 */
export function HighlightLayer({ container, lessonKey }: { container: RefObject<HTMLElement | null>; lessonKey: string }) {
  const [mode, setMode] = React.useState<Mode>(null)
  const highlights = useStudy((s) => s.highlights[lessonKey] ?? NONE)
  const editing = mode?.kind === "edit" ? highlights.find((h) => h.id === mode.id) : undefined

  const popover = React.useRef<HTMLDivElement>(null)
  const noteField = React.useRef<HTMLTextAreaElement>(null)
  const openTimer = React.useRef<ReturnType<typeof setTimeout>>(undefined)
  const closeTimer = React.useRef<ReturnType<typeof setTimeout>>(undefined)

  // Shared by the hover handlers and the menu's own pointer handlers, so moving from the mark onto the
  // menu keeps it open. A pinned (clicked-open) menu, or one being typed into, never closes on leave.
  const cancelClose = React.useCallback(() => clearTimeout(closeTimer.current), [])
  const scheduleClose = React.useCallback(() => {
    clearTimeout(openTimer.current)
    clearTimeout(closeTimer.current)
    closeTimer.current = setTimeout(() => {
      setMode((m) => {
        if (m?.kind !== "edit" || m.pinned) return m
        if (popover.current?.contains(document.activeElement)) return m
        return null
      })
    }, HOVER_CLOSE_MS)
  }, [])

  React.useEffect(() => {
    const host = container.current
    if (!host) return
    const openEdit = (mark: HTMLElement, pinned: boolean) => {
      const id = mark.dataset.hl
      if (!id) return
      setMode((m) => {
        // a hover never clobbers a fresh-selection toolbar or a pinned editor; a click always wins
        if (!pinned && (m?.kind === "create" || (m?.kind === "edit" && m.pinned))) return m
        return { kind: "edit", id, rect: mark.getBoundingClientRect(), pinned }
      })
    }
    const onMouseUp = () => {
      const pending = readSelection(host)
      if (pending) setMode({ kind: "create", ...pending })
    }
    const onClick = (e: MouseEvent) => {
      const mark = (e.target as HTMLElement).closest?.("mark[data-hl]")
      if (mark && host.contains(mark) && window.getSelection()?.isCollapsed) openEdit(mark as HTMLElement, true)
    }
    const onOver = (e: MouseEvent) => {
      const mark = (e.target as HTMLElement).closest?.("mark[data-hl]")
      if (!mark || !host.contains(mark) || !window.getSelection()?.isCollapsed) return
      cancelClose()
      clearTimeout(openTimer.current)
      openTimer.current = setTimeout(() => openEdit(mark as HTMLElement, false), HOVER_OPEN_MS)
    }
    const onOut = (e: MouseEvent) => {
      if (!(e.target as HTMLElement).closest?.("mark[data-hl]")) return
      // moving onto the menu, or straight onto another mark, must not start a close
      const to = e.relatedTarget as HTMLElement | null
      if (to && (to.closest?.("mark[data-hl]") || popover.current?.contains(to))) return
      scheduleClose()
    }
    const onSelChange = () => {
      // a cleared selection dismisses the create toolbar, but leaves an open editor alone
      if (window.getSelection()?.isCollapsed) setMode((m) => (m?.kind === "create" ? null : m))
    }
    const onScroll = () => setMode(null)
    host.addEventListener("mouseup", onMouseUp)
    host.addEventListener("click", onClick)
    host.addEventListener("mouseover", onOver)
    host.addEventListener("mouseout", onOut)
    document.addEventListener("selectionchange", onSelChange)
    window.addEventListener("scroll", onScroll, true)
    return () => {
      clearTimeout(openTimer.current)
      clearTimeout(closeTimer.current)
      host.removeEventListener("mouseup", onMouseUp)
      host.removeEventListener("click", onClick)
      host.removeEventListener("mouseover", onOver)
      host.removeEventListener("mouseout", onOut)
      document.removeEventListener("selectionchange", onSelChange)
      window.removeEventListener("scroll", onScroll, true)
    }
  }, [container, cancelClose, scheduleClose])

  // put the cursor in the comment box when the menu opens for commenting (not on an ordinary hover)
  React.useEffect(() => {
    if (mode?.kind === "edit" && mode.focusNote) noteField.current?.focus()
  }, [mode])

  // an open editor is dismissed by Escape or a press outside it (but not on a mark, which reopens it)
  React.useEffect(() => {
    if (mode?.kind !== "edit") return
    const onDown = (e: PointerEvent) => {
      const t = e.target as HTMLElement
      if (!popover.current?.contains(t) && !t.closest?.("mark[data-hl]")) setMode(null)
    }
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && setMode(null)
    document.addEventListener("pointerdown", onDown, true)
    document.addEventListener("keydown", onKey)
    return () => {
      document.removeEventListener("pointerdown", onDown, true)
      document.removeEventListener("keydown", onKey)
    }
  }, [mode])

  if (mode?.kind === "create") {
    const add = (color: string) => {
      study.addHighlight(lessonKey, { ...mode.anchor, color })
      window.getSelection()?.removeAllRanges()
      setMode(null)
    }
    // highlight (first colour) and jump straight into a comment on the new highlight
    const addWithComment = () => {
      const id = study.addHighlight(lessonKey, { ...mode.anchor, color: COLORS[0].color })
      window.getSelection()?.removeAllRanges()
      setMode({ kind: "edit", id, rect: mode.rect, pinned: true, focusNote: true })
    }
    return (
      <div
        className="-translate-x-1/2 fixed z-50 flex items-center gap-1 rounded-full border border-border bg-popover px-2 py-1.5 shadow-md"
        style={floatStyle(mode.rect, 224)}
      >
        <Swatches onPick={add} />
        <span className="mx-0.5 h-5 w-px bg-border" aria-hidden />
        <button
          type="button"
          aria-label="Highlight and comment"
          onMouseDown={(e) => e.preventDefault()}
          onClick={addWithComment}
          className="inline-flex size-6 items-center justify-center rounded-full text-muted-foreground transition-colors hover:bg-accent hover:text-foreground"
        >
          <MessageSquarePlus className="size-4" aria-hidden />
        </button>
      </div>
    )
  }

  if (mode?.kind === "edit" && editing) {
    return (
      <div
        key={mode.id}
        ref={popover}
        role="dialog"
        aria-label="Edit highlight"
        onMouseEnter={cancelClose}
        onMouseLeave={scheduleClose}
        className="-translate-x-1/2 fixed z-50 flex w-64 flex-col gap-2 rounded-xl border border-border bg-popover p-2.5 shadow-lg"
        style={floatStyle(mode.rect, 256, true)}
      >
        <div className="flex items-center justify-between gap-2">
          <div className="flex items-center gap-1.5">
            <Swatches active={editing.color} onPick={(color) => study.setHighlightColor(lessonKey, mode.id, color)} />
          </div>
          <button
            type="button"
            onClick={() => {
              study.deleteHighlight(lessonKey, mode.id)
              setMode(null)
            }}
            aria-label="Delete highlight"
            className="inline-flex size-7 items-center justify-center rounded-md text-muted-foreground transition-colors hover:bg-accent hover:text-foreground"
          >
            <Trash2 className="size-3.5" aria-hidden />
          </button>
        </div>
        <textarea
          ref={noteField}
          // the comment is a local draft; saved on blur so the lesson is not repainted on every keystroke
          defaultValue={editing.note ?? ""}
          onBlur={(e) => study.setHighlightNote(lessonKey, mode.id, e.target.value)}
          placeholder="Add a comment…"
          rows={3}
          className="w-full resize-none rounded-md border border-border bg-background px-2 py-1.5 text-sm outline-none focus:ring-2 focus:ring-ring"
        />
      </div>
    )
  }

  return null
}
