/**
 * The study note editor's TipTap extensions: a text-only port of the Discord editor.
 *
 * StarterKit supplies the base nodes (doc, paragraph, history, lists, blockquote,
 * heading). Its marks and a few nodes are turned off because the ported live-markdown
 * extensions replace them: typing `**bold**` keeps the `**` as real, muted text rather
 * than swallowing it, which is the Discord editing feel. Code fences are a mark over
 * paragraph text (CodeFenceMark) with decorations for live preview and highlighting, so
 * StarterKit's codeBlock is off too.
 *
 * Dropped from Discord: emoji, stickers, mentions, chat keymaps, max-length, links, and
 * the whole tiptap-markdown serialization layer (notes are stored as TipTap JSON).
 */
import type { Extensions } from "@tiptap/core"
import StarterKit from "@tiptap/starter-kit"

import { BoldMark } from "./extensions/bold-mark"
import { CodeFenceHighlight } from "./extensions/code-fence-highlight"
import { CodeFenceIntegrity } from "./extensions/code-fence-integrity"
import { CodeFenceLivePreview } from "./extensions/code-fence-live-preview"
import { CodeFenceMark } from "./extensions/code-fence-mark"
import { CodeFenceProvisional } from "./extensions/code-fence-provisional"
import { CodeFenceSpacing } from "./extensions/code-fence-spacing"
import { CodeMark } from "./extensions/code-mark"
import { DoubleClickSelectContent } from "./extensions/double-click-select-content"
import { HardBreakNode } from "./extensions/hard-break-node"
import { ItalicMark } from "./extensions/italic-mark"
import { MarkdownDelimiterIntegrity } from "./extensions/markdown-delimiter-integrity"
import { MarkdownDelimiterMark } from "./extensions/markdown-delimiter-mark"
import { SlateLeafDecorations } from "./extensions/slate-leaf-decorations"
import { SpoilerMark } from "./extensions/spoiler-mark"
import { StrikeMark } from "./extensions/strike-mark"
import { TextNode } from "./extensions/text-node"
import { UnderlineMark } from "./extensions/underline-mark"

export const studyExtensions: Extensions = [
  StarterKit.configure({
    bold: false,
    italic: false,
    strike: false,
    code: false,
    underline: false,
    codeBlock: false,
    hardBreak: false,
    text: false,
    horizontalRule: false,
    link: false,
  }),
  TextNode,
  HardBreakNode,
  MarkdownDelimiterMark,
  // SpoilerMark first, to keep it the outermost wrapping mark
  SpoilerMark,
  BoldMark,
  ItalicMark,
  StrikeMark,
  CodeMark,
  UnderlineMark,
  CodeFenceMark,
  MarkdownDelimiterIntegrity,
  SlateLeafDecorations,
  DoubleClickSelectContent,
  CodeFenceIntegrity,
  CodeFenceHighlight,
  CodeFenceLivePreview,
  CodeFenceProvisional,
  CodeFenceSpacing,
]
