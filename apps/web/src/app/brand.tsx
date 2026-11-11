import { cn } from "@/lib/utils"

/** the rail-switch mark: two tracks branching to a pair of nodes, drawn in the current text colour.
 *  The whole app's logo, so the sidebar and the home page's top bar read as one product. With `live`
 *  the two nodes pulse like signal lamps (see `.mark-live` in index.css). */
export function Mark({ className, live }: { className?: string; live?: boolean }) {
  return (
    <svg
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={2}
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden
      className={cn("size-7 shrink-0", live && "mark-live", className)}
    >
      <path d="M3 18h7l5-6M3 12h4" />
      <path d="M14 6h7M14 6l-4 5" />
      <circle className="mark-node" cx="20" cy="6" r="1.4" fill="currentColor" stroke="none" />
      <circle className="mark-node" cx="20" cy="18" r="1.4" fill="currentColor" stroke="none" />
      <path d="M15 18h5" />
    </svg>
  )
}

/** the word with the yellow full stop that makes it the mark. The dot is `var(--marker)` and the
 *  face is the display font, so put it inside the `.landing` scope that sets both. */
export function Wordmark({ className }: { className?: string }) {
  return (
    <span className={cn("font-display font-bold tracking-tight", className)}>
      Switchyard<span style={{ color: "var(--marker)" }}>.</span>
    </span>
  )
}
