/**
 * The yellow highlighter under part of a heading. Two hand-drawn strokes, behind the words, so it
 * reads as marker on paper rather than a border. It is the one spot of colour the landing, the
 * sandbox and the review pages share, so they read as one family. It draws in `var(--marker)`,
 * which the `.landing` scope sets, so wrap it in an element that carries that class.
 */
export function Marker({ children }: { children: React.ReactNode }) {
  return (
    <span className="relative inline-block">
      <span className="relative z-10">{children}</span>
      <svg
        aria-hidden
        className="absolute inset-x-0 bottom-[0.02em] -z-0 h-[0.3em] w-full overflow-visible"
        viewBox="0 0 300 16"
        preserveAspectRatio="none"
        fill="none"
      >
        <path d="M12 8 C 90 4, 205 5, 288 7" stroke="var(--marker)" strokeWidth="6.5" strokeLinecap="round" opacity="0.9" />
        <path d="M16 12 C 100 9.5, 210 10.5, 284 11" stroke="var(--marker)" strokeWidth="3" strokeLinecap="round" opacity="0.5" />
      </svg>
    </span>
  )
}
