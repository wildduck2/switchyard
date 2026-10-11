import "@xterm/xterm/css/xterm.css"

import { FitAddon } from "@xterm/addon-fit"
import { WebLinksAddon } from "@xterm/addon-web-links"
import { type ITheme, Terminal as XTerm } from "@xterm/xterm"
import { useEffect, useRef } from "react"

import { termId } from "@switchyard/kit/protocol"

import { cn } from "@/lib/utils"
import { runner } from "@/sandbox/runner-client"

let probe: CanvasRenderingContext2D | null = null

/** resolve any CSS color (oklch, hsl, named…) to #rrggbb, which xterm needs */
function toHex(css: string) {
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

function theme(): ITheme {
  const cs = getComputedStyle(document.documentElement)
  const v = (n: string) => toHex(cs.getPropertyValue(n).trim())
  const dark = document.documentElement.classList.contains("dark")
  return {
    background: v("--card"),
    foreground: v("--foreground"),
    cursor: v("--foreground"),
    cursorAccent: v("--card"),
    selectionBackground: dark ? "#3f3f46" : "#d4d4d8",
    black: dark ? "#27272a" : "#18181b",
    brightBlack: "#71717a",
    red: dark ? "#f87171" : "#dc2626",
    brightRed: "#ef4444",
    green: dark ? "#4ade80" : "#16a34a",
    brightGreen: "#22c55e",
    yellow: dark ? "#facc15" : "#ca8a04",
    brightYellow: "#eab308",
    blue: dark ? "#60a5fa" : "#2563eb",
    brightBlue: "#3b82f6",
    magenta: dark ? "#c084fc" : "#9333ea",
    brightMagenta: "#a855f7",
    cyan: dark ? "#22d3ee" : "#0891b2",
    brightCyan: "#06b6d4",
    white: dark ? "#e4e4e7" : "#a1a1aa",
    brightWhite: dark ? "#fafafa" : "#52525b",
  }
}

/**
 * One xterm per term, made on first use and kept for the page's life. A view that goes and
 * comes back (the dock hidden and shown, another node's tab) gets the same screen back, with the
 * modes a full-screen program set: the editor's mouse and focus reports, the alternate screen.
 * Replaying the output instead loses them once its start has been cut off, and with the focus
 * reports goes the editor's save on losing focus.
 */
interface View {
  xterm: XTerm
  fit: FitAddon
  /** the xterm's own element, moved into whichever view shows it */
  box: HTMLDivElement
}
const views = new Map<string, View>()

function viewOf(term: string): View {
  const had = views.get(term)
  if (had) return had
  const box = document.createElement("div")
  box.style.height = box.style.width = "100%"
  const xterm = new XTerm({
    fontFamily: '"JetBrains Mono Variable", ui-monospace, SFMono-Regular, Menlo, monospace',
    fontSize: 13,
    lineHeight: 1.25,
    cursorBlink: true,
    scrollback: 5000,
    allowProposedApi: false,
    // Option-drag selects text on a Mac while a program such as the editor has the mouse; Shift-drag does elsewhere
    macOptionClickForcesSelection: true,
    theme: theme(),
  })
  const fit = new FitAddon()
  xterm.loadAddon(fit)
  xterm.loadAddon(new WebLinksAddon())
  const replay = runner.buffer(term)
  if (replay) xterm.write(replay)
  runner.onData(term, (d) => xterm.write(d))
  xterm.onData((d) => runner.input(term, d))
  const v = { xterm, fit, box }
  views.set(term, v)
  if (views.size === 1) {
    new MutationObserver(() => {
      const t = theme()
      for (const { xterm } of views.values()) xterm.options.theme = t
    }).observe(document.documentElement, { attributes: true, attributeFilter: ["class"] })
  }
  return v
}

/** xterm.js view onto a session: a node's shell (`node1`…) or the editor */
export function Terminal({ term, className }: { term: string; className?: string }) {
  const host = useRef<HTMLDivElement>(null)

  useEffect(() => {
    const el = host.current
    if (!el) return
    const v = viewOf(term)
    el.appendChild(v.box)
    if (!v.xterm.element) v.xterm.open(v.box)

    const doFit = () => {
      if (!el.offsetWidth || !el.offsetHeight) return
      try {
        v.fit.fit()
        runner.resize(term, v.xterm.cols, v.xterm.rows)
      } catch {
        /* not attached yet */
      }
    }
    doFit()
    runner.attachTerminal(term, v.xterm.cols, v.xterm.rows)

    const ro = new ResizeObserver(() => requestAnimationFrame(doFit))
    ro.observe(el)
    const focus = (e: Event) => {
      const d = (e as CustomEvent<{ node?: number; term?: string }>).detail
      if ((d?.term ?? termId(d?.node ?? 1)) === term) v.xterm.focus()
    }
    window.addEventListener("switchyard:terminal", focus)

    return () => {
      ro.disconnect()
      window.removeEventListener("switchyard:terminal", focus)
      v.box.remove()
    }
  }, [term])

  return <div ref={host} className={cn("h-full min-h-0 w-full overflow-hidden bg-card px-3 py-2 [&_.xterm-viewport]:!bg-transparent", className)} />
}
