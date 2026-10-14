/**
 * Small SVG toolkit for lesson diagrams. Colors come from theme tokens, so diagrams
 * work in light and dark mode.
 */
import { createContext, type ReactNode, useContext, useEffect, useId, useLayoutEffect, useRef, useState } from "react"

import { cn } from "@gentleduck/libs/cn"

/** whether there is more to scroll to on each side of a horizontal scroller */
function useScrollEdges() {
  const ref = useRef<HTMLDivElement>(null)
  const [edges, setEdges] = useState({ start: false, end: false })
  useEffect(() => {
    const el = ref.current
    if (!el) return
    const update = () => {
      const start = el.scrollLeft > 1
      const end = el.scrollLeft < el.scrollWidth - el.clientWidth - 1
      setEdges((e) => (e.start === start && e.end === end ? e : { start, end }))
    }
    update()
    const ro = new ResizeObserver(update)
    ro.observe(el)
    el.addEventListener("scroll", update, { passive: true })
    return () => {
      ro.disconnect()
      el.removeEventListener("scroll", update)
    }
  }, [])
  return { ref, edges }
}

/**
 * What the host app adds around every figure: `action` sits in the card's corner (the app's
 * enlarge button), and `large` draws the figure to fill a dialog instead of the text column.
 */
export const FigureContext = createContext<{ action?: ReactNode; large?: boolean }>({})

export function Figure({
  children,
  caption,
  viewBox,
  minWidth = 560,
  label,
}: {
  children: ReactNode
  caption?: string
  viewBox: string
  minWidth?: number
  label: string
}) {
  // below minWidth the diagram scrolls instead of shrinking; fade the side that has more
  const { ref, edges } = useScrollEdges()
  const { action, large } = useContext(FigureContext)
  const fade = edges.start || edges.end
  // enlarged, never below the drawing's own size, so a phone pans across it at full size
  const least = large ? Math.max(minWidth, Number(viewBox.split(/\s+/)[2]) || 0) : minWidth
  const mask = `linear-gradient(to right, ${edges.start ? "transparent, #000 40px" : "#000"}, ${edges.end ? "#000 calc(100% - 40px), transparent" : "#000"})`
  return (
    <figure className={cn("not-prose", large ? "m-0" : "group/figure my-7")}>
      <div className={cn("relative rounded-xl", !large && "border bg-card")}>
        {action && <div className="absolute top-2 right-2 z-10">{action}</div>}
        <div
          ref={ref}
          // focusable only while it overflows, so the keyboard can scroll it
          tabIndex={fade ? 0 : undefined}
          className="overflow-x-auto rounded-xl px-3 py-4 outline-none focus-visible:ring-2 focus-visible:ring-ring sm:px-5"
          style={fade ? { maskImage: mask, WebkitMaskImage: mask } : undefined}
        >
          <svg
            viewBox={viewBox}
            role="img"
            aria-label={label}
            className="mx-auto block h-auto w-full"
            // in a dialog, as large as fits the screen's height too
            style={{ minWidth: least, maxHeight: large ? "calc(100dvh - 12rem)" : undefined, fontFeatureSettings: '"calt" 0, "liga" 0' }}
          >
            {children}
          </svg>
        </div>
      </div>
      {caption && <figcaption className="mt-2 text-center text-xs text-muted-foreground">{caption}</figcaption>}
    </figure>
  )
}

/**
 * How much smaller a label that is not code draws than the size it was laid out at. The diagrams
 * were measured in Geist, a proportional face; the site now sets everything in JetBrains Mono,
 * whose every glyph is 0.6em wide, about a tenth wider than Geist's average. Code labels were
 * monospace all along, so they keep their size.
 */
const SANS = 0.9

type Tone = "plain" | "muted" | "accent" | "strong" | "success" | "warning" | "danger"

const TONE: Record<Tone, { box: string; text: string }> = {
  plain: { box: "fill-card stroke-border", text: "fill-foreground" },
  muted: { box: "fill-muted stroke-border", text: "fill-foreground" },
  accent: { box: "fill-[color-mix(in_oklab,var(--info)_10%,var(--card))] stroke-[color-mix(in_oklab,var(--info)_45%,var(--card))]", text: "fill-foreground" },
  strong: { box: "fill-primary stroke-primary", text: "fill-primary-foreground" },
  success: {
    box: "fill-[color-mix(in_oklab,var(--success)_12%,var(--card))] stroke-[color-mix(in_oklab,var(--success)_50%,var(--card))]",
    text: "fill-foreground",
  },
  warning: {
    box: "fill-[color-mix(in_oklab,var(--warning)_14%,var(--card))] stroke-[color-mix(in_oklab,var(--warning)_55%,var(--card))]",
    text: "fill-foreground",
  },
  danger: {
    box: "fill-[color-mix(in_oklab,var(--destructive)_10%,var(--card))] stroke-[color-mix(in_oklab,var(--destructive)_45%,var(--card))]",
    text: "fill-foreground",
  },
}

/**
 * The size a label of `size` draws at to fit `max` across, measured `len` across at `size`. It
 * never shrinks below three quarters: past that the label is too long for its box, and is left to
 * run over where it shows, rather than shrunk until it cannot be read.
 */
export function fitSize(size: number, max: number, len: number) {
  return len > max ? Math.max(size * 0.75, (size * max) / len) : size
}

/**
 * A box's line of text, drawn smaller when it would run past the box's sides. It is measured
 * again once the fonts have loaded, since a label sized in one face can be wider in another, and
 * the box around it cannot grow.
 */
function FitText({ x, y, max, size, className, children }: { x: number; y: number; max: number; size: number; className?: string; children: ReactNode }) {
  const ref = useRef<SVGTextElement>(null)
  // after every render, since the words, their size or the box may each have changed
  useLayoutEffect(() => {
    const el = ref.current
    if (!el || typeof el.getComputedTextLength !== "function") return
    let live = true
    const fit = () => {
      if (!live) return
      el.style.fontSize = `${size}px`
      el.style.fontSize = `${fitSize(size, max, el.getComputedTextLength())}px`
    }
    fit()
    document.fonts?.ready.then(fit)
    return () => {
      live = false
    }
  })
  return (
    <text ref={ref} x={x} y={y} textAnchor="middle" dominantBaseline="central" className={className} style={{ fontSize: size }}>
      {children}
    </text>
  )
}

export function Box({
  x,
  y,
  w,
  h,
  tone = "plain",
  label,
  sub,
  mono,
  r = 8,
  dashed,
  align = "middle",
  className,
}: {
  x: number
  y: number
  w: number
  h: number
  tone?: Tone
  label?: ReactNode
  sub?: ReactNode
  mono?: boolean
  r?: number
  dashed?: boolean
  align?: "middle" | "top"
  className?: string
}) {
  const t = TONE[tone]
  const cy = align === "top" ? y + 18 : sub ? y + h / 2 - 7 : y + h / 2
  return (
    <g className={className}>
      <rect x={x} y={y} width={w} height={h} rx={r} className={cn(t.box, "stroke-[1.25]")} strokeDasharray={dashed ? "4 4" : undefined} />
      {label && (
        <FitText x={x + w / 2} y={cy} max={w - 16} size={mono ? 13 : 14 * SANS} className={cn(t.text, "font-semibold", mono && "font-mono")}>
          {label}
        </FitText>
      )}
      {sub && (
        <FitText x={x + w / 2} y={cy + 17} max={w - 16} size={12 * SANS} className={tone === "strong" ? "fill-primary-foreground/75" : "fill-muted-foreground"}>
          {sub}
        </FitText>
      )}
    </g>
  )
}

export function Text({
  x,
  y,
  children,
  size = 12,
  anchor = "middle",
  muted,
  mono,
  bold,
  className,
}: {
  x: number
  y: number
  children: ReactNode
  size?: number
  anchor?: "start" | "middle" | "end"
  muted?: boolean
  mono?: boolean
  bold?: boolean
  className?: string
}) {
  return (
    <text
      x={x}
      y={y}
      textAnchor={anchor}
      dominantBaseline="central"
      className={cn(muted ? "fill-muted-foreground" : "fill-foreground", mono && "font-mono", bold && "font-semibold", className)}
      style={{ fontSize: mono ? size : size * SANS }}
    >
      {children}
    </text>
  )
}

/** straight or elbow arrow; pass points as [x, y] pairs */
export function Arrow({
  points,
  label,
  labelAt,
  dashed,
  tone = "muted",
  mono = true,
}: {
  points: [number, number][]
  label?: string
  labelAt?: [number, number]
  dashed?: boolean
  tone?: "muted" | "strong" | "success" | "danger"
  mono?: boolean
}) {
  const id = useId().replace(/:/g, "")
  const cls =
    tone === "strong" ? "stroke-foreground" : tone === "success" ? "stroke-success" : tone === "danger" ? "stroke-destructive" : "stroke-muted-foreground"
  const head = tone === "strong" ? "fill-foreground" : tone === "success" ? "fill-success" : tone === "danger" ? "fill-destructive" : "fill-muted-foreground"
  const d = points.map((p, i) => `${i ? "L" : "M"}${p[0]},${p[1]}`).join(" ")
  const mid = labelAt ?? [(points[0][0] + points[points.length - 1][0]) / 2, (points[0][1] + points[points.length - 1][1]) / 2 - 10]
  return (
    <g>
      <defs>
        <marker id={id} viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
          <path d="M0,0 L10,5 L0,10 z" className={head} />
        </marker>
      </defs>
      <path
        d={d}
        fill="none"
        className={cn(cls, "stroke-[1.5]")}
        strokeDasharray={dashed ? "5 4" : undefined}
        markerEnd={`url(#${id})`}
        strokeLinejoin="round"
      />
      {label && (
        <g>
          <text
            x={mid[0]}
            y={mid[1]}
            textAnchor="middle"
            dominantBaseline="central"
            className={cn("fill-muted-foreground", mono && "font-mono")}
            style={{ fontSize: mono ? 12.5 : 12.5 * SANS }}
            paintOrder="stroke"
            stroke="var(--card)"
            strokeWidth={5}
          >
            {label}
          </text>
        </g>
      )}
    </g>
  )
}
