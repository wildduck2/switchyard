/**
 * What this browser keeps across reloads: the dock's node, width and editor, the sidebar's open
 * modules, the place on a page, and exercise drafts. A browser that refuses storage reads as empty
 * and keeps nothing, so the page still works and forgets on reload.
 */
export type Store = Pick<Storage, "getItem" | "setItem">

export const browserStore: Store = {
  getItem(key) {
    try {
      return localStorage.getItem(key)
    } catch {
      return null
    }
  },
  setItem(key, value) {
    try {
      localStorage.setItem(key, value)
    } catch {
      // refused, or full: the value lasts as long as the page
    }
  },
}

/** the value kept under `key`, or undefined when there is none or it does not parse */
export function readJson(key: string, store: Store = browserStore): unknown {
  const text = store.getItem(key)
  if (text === null) return undefined
  try {
    return JSON.parse(text)
  } catch {
    return undefined
  }
}

export function writeJson(key: string, value: unknown, store: Store = browserStore): void {
  store.setItem(key, JSON.stringify(value))
}

/** a plain object, as JSON reads one */
export const isRecord = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v)

/** `store` for react-resizable-panels, which parses what it reads as it renders and throws on anything but an object */
export function objectsOnly(store: Store = browserStore): Store {
  return {
    getItem(key) {
      const v = readJson(key, store)
      return isRecord(v) ? JSON.stringify(v) : null
    },
    setItem: (key, value) => store.setItem(key, value),
  }
}
