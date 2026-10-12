/** A localStorage of a test's own, which can refuse like a browser with storage turned off */
import type { Store } from "../stored"

export function memoryStore(): Store & { map: Map<string, string>; refuse: boolean } {
  const map = new Map<string, string>()
  const store = {
    map,
    refuse: false,
    getItem(key: string) {
      if (store.refuse) throw new DOMException("The storage is off", "SecurityError")
      return map.get(key) ?? null
    },
    setItem(key: string, value: string) {
      if (store.refuse) throw new DOMException("The storage is off", "SecurityError")
      map.set(key, value)
    },
  }
  return store
}
