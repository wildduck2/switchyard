/**
 * The learner's choice to have a lesson turn on the add-ons it needs without asking. It is kept in
 * this browser; the sandbox page's switch and the gate's checkbox are the one setting.
 */
import { useSyncExternalStore } from "react"

const KEY = "switchyard.addons.auto"
const listeners = new Set<() => void>()

function read(): boolean {
  try {
    return localStorage.getItem(KEY) === "on"
  } catch {
    return false
  }
}

let auto = read()

export function autoAddons(): boolean {
  return auto
}

export function setAutoAddons(on: boolean) {
  auto = on
  try {
    if (on) localStorage.setItem(KEY, "on")
    else localStorage.removeItem(KEY)
  } catch {
    // a browser that refuses storage keeps the choice for this page
  }
  for (const l of listeners) l()
}

function subscribe(l: () => void) {
  listeners.add(l)
  return () => {
    listeners.delete(l)
  }
}

export function useAutoAddons(): boolean {
  return useSyncExternalStore(subscribe, autoAddons, () => false)
}
