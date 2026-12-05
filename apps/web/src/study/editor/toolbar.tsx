import { Bold, Code, EyeOff, Heading2, Italic, List, ListOrdered, type LucideIcon, Quote, Strikethrough, Underline } from "lucide-react"
import type { Editor } from "@tiptap/react"

import { cn } from "@/lib/utils"

interface ToolbarButton {
  label: string
  icon: LucideIcon
  run: (editor: Editor) => void
  isActive: (editor: Editor) => boolean
}

/** One button per formatting command the ported marks and StarterKit expose. Code fences have no toggle; you type ``` for them. */
const BUTTONS: ToolbarButton[] = [
  { label: "Bold", icon: Bold, run: (e) => e.chain().focus().toggleBold().run(), isActive: (e) => e.isActive("bold") },
  { label: "Italic", icon: Italic, run: (e) => e.chain().focus().toggleItalic().run(), isActive: (e) => e.isActive("italic") },
  { label: "Underline", icon: Underline, run: (e) => e.chain().focus().toggleUnderline().run(), isActive: (e) => e.isActive("underline") },
  { label: "Strikethrough", icon: Strikethrough, run: (e) => e.chain().focus().toggleStrike().run(), isActive: (e) => e.isActive("strike") },
  { label: "Inline code", icon: Code, run: (e) => e.chain().focus().toggleCode().run(), isActive: (e) => e.isActive("code") },
  { label: "Spoiler", icon: EyeOff, run: (e) => e.chain().focus().toggleSpoiler().run(), isActive: (e) => e.isActive("spoiler") },
  { label: "Heading", icon: Heading2, run: (e) => e.chain().focus().toggleHeading({ level: 2 }).run(), isActive: (e) => e.isActive("heading", { level: 2 }) },
  { label: "Bullet list", icon: List, run: (e) => e.chain().focus().toggleBulletList().run(), isActive: (e) => e.isActive("bulletList") },
  { label: "Numbered list", icon: ListOrdered, run: (e) => e.chain().focus().toggleOrderedList().run(), isActive: (e) => e.isActive("orderedList") },
  { label: "Quote", icon: Quote, run: (e) => e.chain().focus().toggleBlockquote().run(), isActive: (e) => e.isActive("blockquote") },
]

/** The note editor's formatting bar. Buttons are disabled until the editor exists; mousedown is prevented so a click never steals focus from the text. */
export function StudyToolbar({ editor }: { editor: Editor | null }) {
  return (
    <div role="toolbar" aria-label="Formatting" className="flex flex-wrap items-center gap-0.5 border-border/60 border-b px-1.5 py-1">
      {BUTTONS.map(({ label, icon: Icon, run, isActive }) => {
        const active = editor ? isActive(editor) : false
        return (
          <button
            key={label}
            type="button"
            aria-label={label}
            title={label}
            aria-pressed={active}
            disabled={!editor}
            onMouseDown={(event) => {
              event.preventDefault()
              if (editor) run(editor)
            }}
            className={cn(
              "inline-flex size-7 items-center justify-center rounded-md text-muted-foreground transition-colors",
              "hover:bg-accent hover:text-foreground disabled:pointer-events-none disabled:opacity-40",
              active && "bg-accent text-foreground",
            )}
          >
            <Icon className="size-4" aria-hidden />
          </button>
        )
      })}
    </div>
  )
}
