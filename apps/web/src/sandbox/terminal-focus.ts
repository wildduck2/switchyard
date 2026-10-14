/**
 * The terminal the learner asked to type in: they picked its tab, or ran a code block in it.
 *
 * The view of that term takes the ask once it shows and focuses its xterm, so typing works without
 * a click into it first. Asking is apart from showing because the view may not exist yet (another
 * node's view is made on the switch) or may still be hidden behind the editor. An ask is used up
 * when taken: a view that shows again for another reason, such as the sandbox coming back after a
 * reset, leaves the focus where it is.
 */
export function createTerminalFocus() {
  let pending: string | null = null
  let asks = 0
  const listeners = new Set<() => void>()
  return {
    ask(term: string) {
      pending = term
      asks++
      for (const l of listeners) l()
    },
    /** whether the view of `term`, now shown, takes the focus: once per ask, for the term asked for */
    take(term: string): boolean {
      if (pending !== term) return false
      pending = null
      return true
    },
    /** how many asks there have been: a view rereads `take` when it moves */
    asked: () => asks,
    subscribe(l: () => void) {
      listeners.add(l)
      return () => {
        listeners.delete(l)
      }
    },
  }
}

export const terminalFocus = createTerminalFocus()
