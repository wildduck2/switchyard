import { cn } from "@/lib/utils"

const cssVars = (o: Record<string, string>) => o as React.CSSProperties

/** the switch, piece by piece. Each rail and node carries the offset it flies in from (--tx/--ty) and
 *  a little spin (--rot), so the live mark gathers itself from scattered parts into the logo, holds,
 *  then scatters and gathers again (see `.mark-live` in index.css). */
const PARTS: { d?: string; cx?: number; cy?: number; r?: number; tx: number; ty: number; rot?: number }[] = [
  { d: "M3 18h7l5-6", tx: -5, ty: 5, rot: -18 }, // the trunk, in from the left to the junction
  { d: "M3 12h4", tx: -7, ty: -2, rot: 12 }, // the short left stub
  { d: "M14 6h7", tx: 5, ty: -6, rot: 18 }, // the top rail
  { d: "M14 6l-4 5", tx: -1, ty: -7, rot: -12 }, // the branch
  { d: "M15 18h5", tx: 6, ty: 4, rot: 14 }, // the bottom rail
  { cx: 20, cy: 6, r: 1.4, tx: 6, ty: -5 }, // the top node
  { cx: 20, cy: 18, r: 1.4, tx: 6, ty: 5 }, // the bottom node
]

/** small sparks that drift around the mark while it runs */
const DOTS = [
  { cx: 2.5, cy: 4, r: 0.6, dx: -1, dy: -1, delay: "0s" },
  { cx: 22, cy: 9, r: 0.6, dx: 1.5, dy: -0.5, delay: "0.9s" },
  { cx: 6, cy: 22, r: 0.5, dx: -1, dy: 1.5, delay: "1.7s" },
  { cx: 19, cy: 2.5, r: 0.5, dx: 0.5, dy: -1.5, delay: "2.4s" },
  { cx: 23, cy: 20, r: 0.6, dx: 1.5, dy: 1, delay: "1.3s" },
]

/** the rail-switch mark: two tracks branching to a pair of nodes, drawn in the current text colour.
 *  The whole app's logo, so the sidebar and the home page's top bar read as one product. */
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
      {PARTS.map((p) => {
        const v = cssVars({ "--tx": `${p.tx}px`, "--ty": `${p.ty}px`, "--rot": `${p.rot ?? 0}deg` })
        return p.d ? (
          <path key={p.d} className="mark-part" d={p.d} style={v} />
        ) : (
          <circle key={`${p.cx}-${p.cy}`} className="mark-part" cx={p.cx} cy={p.cy} r={p.r} fill="currentColor" stroke="none" style={v} />
        )
      })}
      {DOTS.map((p) => (
        <circle
          key={`${p.cx}-${p.cy}`}
          className="mark-dot"
          cx={p.cx}
          cy={p.cy}
          r={p.r}
          stroke="none"
          style={cssVars({ "--dx": `${p.dx}px`, "--dy": `${p.dy}px`, animationDelay: p.delay })}
        />
      ))}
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
