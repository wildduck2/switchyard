/** Whose shell the dock's terminal is, kept in this browser so a reload opens the same one */
import type { TermAs } from "@switchyard/kit/protocol"

import { browserStore, type Store } from "@/lib/stored"

const KEY = "switchyard.terminal.as"

export function savedAs(store: Store = browserStore): TermAs {
  return store.getItem(KEY) === "root" ? "root" : "user"
}

export function saveAs(as: TermAs, store: Store = browserStore): void {
  store.setItem(KEY, as)
}

/** the terminal the dock opens: the one picked on a profile with a user, the profile's own shell on one without */
export function dockAs(user: string | undefined, picked: TermAs): TermAs {
  return user ? picked : "user"
}
