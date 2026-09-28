import { useEffect, useRef } from "react"

import { Dialog, DialogContent, DialogDescription, DialogTitle } from "@/ui/dialog"

export const mac = typeof navigator !== "undefined" && /Mac|iPhone|iPad/.test(navigator.userAgent)
const mod = mac ? "⌘" : "Ctrl"

export const SHORTCUTS: { keys: string[][]; what: string }[] = [
  { keys: [[mod, "K"], ["/"]], what: "Search lessons and pages" },
  { keys: [["N"]], what: "Next lesson or module" },
  { keys: [["P"]], what: "Previous lesson or module" },
  { keys: [["T"]], what: "Show or hide the terminal" },
  { keys: [[mod, "B"]], what: "Show or hide the sidebar" },
  { keys: [["?"]], what: "Show these shortcuts" },
]

/** typing into these must never trigger a shortcut */
const typing = (t: EventTarget | null) =>
  t instanceof HTMLElement && (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName) || !!t.closest(".xterm, .cm-editor"))

const follow = (rel: "next" | "prev") => document.querySelector<HTMLAnchorElement>(`a[rel~="${rel}"]`)?.click()

export interface ShortcutActions {
  search: () => void
  help: () => void
  /** absent on pages without a terminal */
  terminal?: () => void
}

export function useShortcuts(actions: ShortcutActions) {
  const latest = useRef(actions)
  latest.current = actions
  useEffect(() => {
    const on = (e: KeyboardEvent) => {
      const a = latest.current
      // Ctrl+K inside the terminal is the shell's kill-line, so only ⌘K works there
      if (e.key === "k" && (e.metaKey || (e.ctrlKey && !typing(e.target)))) {
        e.preventDefault()
        return a.search()
      }
      if (e.metaKey || e.ctrlKey || e.altKey || e.defaultPrevented || typing(e.target)) return
      // an open dialog has the keyboard to itself
      if (document.querySelector('[role="dialog"], [role="alertdialog"]')) return
      const run: Record<string, (() => void) | undefined> = {
        "/": a.search,
        "?": a.help,
        n: () => follow("next"),
        p: () => follow("prev"),
        t: a.terminal,
      }
      const fn = run[e.key]
      if (!fn) return
      e.preventDefault()
      fn()
    }
    window.addEventListener("keydown", on)
    return () => window.removeEventListener("keydown", on)
  }, [])
}

export function ShortcutsDialog({ open, onOpenChange }: { open: boolean; onOpenChange: (open: boolean) => void }) {
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="max-w-md p-5">
        <DialogTitle className="font-semibold">Keyboard shortcuts</DialogTitle>
        <DialogDescription className="mt-1 text-sm text-muted-foreground">
          They work anywhere except while you type in a field or the terminal.
        </DialogDescription>
        <dl className="mt-4 flex flex-col divide-y text-sm">
          {SHORTCUTS.map((s) => (
            <div key={s.what} className="flex items-center justify-between gap-4 py-2.5">
              <dt className="text-muted-foreground">{s.what}</dt>
              <dd className="flex shrink-0 items-center gap-1.5 text-xs text-muted-foreground">
                {s.keys.map((combo, i) => (
                  <span key={combo.join("+")} className="flex items-center gap-1">
                    {i > 0 && <span>or</span>}
                    {combo.map((k) => (
                      <kbd key={k} className="min-w-6 rounded border bg-muted px-1.5 py-0.5 text-center font-mono text-foreground">
                        {k}
                      </kbd>
                    ))}
                  </span>
                ))}
              </dd>
            </div>
          ))}
        </dl>
      </DialogContent>
    </Dialog>
  )
}
