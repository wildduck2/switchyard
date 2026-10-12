/** The node the dock's terminal shows, kept in this browser so a reload opens the same one */
import { browserStore, type Store } from "@/lib/stored"

const KEY = "switchyard.terminal.node"

export function savedNode(store: Store = browserStore): number {
  const n = Number(store.getItem(KEY))
  return Number.isInteger(n) && n >= 1 ? n : 1
}

export function saveNode(n: number, store: Store = browserStore): void {
  store.setItem(KEY, String(n))
}
