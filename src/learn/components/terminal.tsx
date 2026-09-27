import "@xterm/xterm/css/xterm.css"

import { FitAddon } from "@xterm/addon-fit"
import { WebLinksAddon } from "@xterm/addon-web-links"
import { type ITheme, Terminal as XTerm } from "@xterm/xterm"
import { useEffect, useRef } from "react"

import { cn } from "@/lib/utils"
import { runner } from "../engine/runner-client"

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

/** xterm.js view onto the shared sandbox shell */
export function Terminal({ className }: { className?: string }) {
  const host = useRef<HTMLDivElement>(null)

  useEffect(() => {
    const el = host.current
    if (!el) return
    const term = new XTerm({
      fontFamily: '"Geist Mono Variable", ui-monospace, SFMono-Regular, Menlo, monospace',
      fontSize: 13,
      lineHeight: 1.25,
      cursorBlink: true,
      scrollback: 5000,
      allowProposedApi: false,
      theme: theme(),
    })
    const fit = new FitAddon()
    term.loadAddon(fit)
    term.loadAddon(new WebLinksAddon())
    term.open(el)
    if (runner.buffer) term.write(runner.buffer)

    const doFit = () => {
      if (!el.offsetWidth || !el.offsetHeight) return
      try {
        fit.fit()
        runner.resize(term.cols, term.rows)
      } catch {
        /* not attached yet */
      }
    }
    doFit()
    runner.startTerminal(term.cols, term.rows)

    const offData = runner.onData((d) => term.write(d))
    const inputSub = term.onData((d) => runner.input(d))
    const ro = new ResizeObserver(() => requestAnimationFrame(doFit))
    ro.observe(el)
    const mo = new MutationObserver(() => (term.options.theme = theme()))
    mo.observe(document.documentElement, { attributes: true, attributeFilter: ["class"] })
    const focus = () => term.focus()
    window.addEventListener("switchyard:terminal", focus)
    // start the shell again after the sandbox is recreated
    const offState = runner.subscribe(() => runner.startTerminal(term.cols, term.rows))

    return () => {
      offData()
      offState()
      inputSub.dispose()
      ro.disconnect()
      mo.disconnect()
      window.removeEventListener("switchyard:terminal", focus)
      term.dispose()
    }
  }, [])

  return <div ref={host} className={cn("h-full min-h-0 w-full overflow-hidden bg-card px-3 py-2 [&_.xterm-viewport]:!bg-transparent", className)} />
}
