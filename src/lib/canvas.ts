/** Theme colors for canvas drawing, read from the CSS variables in index.css. */
export interface Tokens {
  card: string
  fg: string
  muted: string
  mutedFg: string
  border: string
  primary: string
  primaryFg: string
  success: string
  warning: string
  destructive: string
  pod: string[]
  dark: boolean
}

let cache: Tokens | null = null

let probe: CanvasRenderingContext2D | null = null

/** Resolve any CSS color (oklch, hsl, named…) to #rrggbb so alpha() and shade() can work with it. */
export function toHex(css: string) {
  if (/^#[0-9a-f]{6}$/i.test(css)) return css
  if (!probe) {
    const c = document.createElement("canvas")
    c.width = c.height = 1
    probe = c.getContext("2d", { willReadFrequently: true })
  }
  if (!probe || !css) return css
  probe.clearRect(0, 0, 1, 1)
  probe.fillStyle = "#000"
  probe.fillStyle = css
  probe.fillRect(0, 0, 1, 1)
  const [r, g, b] = probe.getImageData(0, 0, 1, 1).data
  return `#${[r, g, b].map((x) => x.toString(16).padStart(2, "0")).join("")}`
}

function read(): Tokens {
  const cs = getComputedStyle(document.documentElement)
  const g = (v: string) => toHex(cs.getPropertyValue(v).trim())
  return {
    card: g("--card"),
    fg: g("--foreground"),
    muted: g("--muted"),
    mutedFg: g("--muted-foreground"),
    border: g("--border"),
    primary: g("--primary"),
    primaryFg: g("--primary-foreground"),
    success: g("--success"),
    warning: g("--warning"),
    destructive: g("--destructive"),
    pod: Array.from({ length: 16 }, (_, i) => g(`--pod-${i + 1}`)),
    dark: document.documentElement.classList.contains("dark"),
  }
}

export function tokens(): Tokens {
  if (!cache) cache = read()
  return cache
}

if (typeof window !== "undefined") {
  new MutationObserver(() => (cache = null)).observe(document.documentElement, {
    attributes: true,
    attributeFilter: ["class", "style"],
  })
}

/** hex color with alpha */
export function alpha(col: string, a: number) {
  const m = /^#([0-9a-f]{6})$/i.exec(col)
  if (!m) return col
  const n = parseInt(m[1], 16)
  return `rgba(${(n >> 16) & 255},${(n >> 8) & 255},${n & 255},${a})`
}

/** mix a hex color toward white (t > 0) or black (t < 0) */
export function shade(col: string, t: number) {
  const m = /^#([0-9a-f]{6})$/i.exec(col)
  if (!m) return col
  const n = parseInt(m[1], 16)
  const target = t > 0 ? 255 : 0
  const k = Math.abs(t)
  const ch = (v: number) => Math.round(v + (target - v) * k)
  return `rgb(${ch((n >> 16) & 255)},${ch((n >> 8) & 255)},${ch(n & 255)})`
}

export const DPR = () => Math.min(2, window.devicePixelRatio || 1)

/** size a canvas to its CSS width and a fixed CSS height; returns the CSS width */
export function fitCanvas(el: HTMLCanvasElement, height: number) {
  const w = el.clientWidth
  if (!w) return 0
  const d = DPR()
  if (el.width !== Math.round(w * d) || el.height !== Math.round(height * d)) {
    el.width = Math.round(w * d)
    el.height = Math.round(height * d)
    el.style.height = `${height}px`
  }
  return w
}

export function rrect(c: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, r: number) {
  const rr = Math.max(0, Math.min(r, w / 2, h / 2))
  c.beginPath()
  c.moveTo(x + rr, y)
  c.arcTo(x + w, y, x + w, y + h, rr)
  c.arcTo(x + w, y + h, x, y + h, rr)
  c.arcTo(x, y + h, x, y, rr)
  c.arcTo(x, y, x + w, y, rr)
  c.closePath()
}

export const SANS = '"Geist Variable", ui-sans-serif, system-ui, sans-serif'
export const MONO = '"Geist Mono Variable", ui-monospace, Menlo, monospace'
