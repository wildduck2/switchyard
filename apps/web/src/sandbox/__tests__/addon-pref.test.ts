import { afterAll, expect, it } from "bun:test"

const store = new Map<string, string>()
let refuse = false
const guard = () => {
  if (refuse) throw new DOMException("The storage is off", "SecurityError")
}
const storage = {
  getItem(k: string) {
    guard()
    return store.get(k) ?? null
  },
  setItem(k: string, v: string) {
    guard()
    store.set(k, v)
  },
  removeItem(k: string) {
    guard()
    store.delete(k)
  },
}
// the module reads localStorage as it loads, so the fake is in place first — and writable, and
// taken back off at the end, because the test files after this one share this global
const was = Object.getOwnPropertyDescriptor(globalThis, "localStorage")
Object.defineProperty(globalThis, "localStorage", { value: storage, writable: true, configurable: true })
afterAll(() => {
  if (was) Object.defineProperty(globalThis, "localStorage", was)
  else Reflect.deleteProperty(globalThis, "localStorage")
})
const { autoAddons, setAutoAddons } = await import("../addon-pref")

it("keeps the learner's choice in this browser", () => {
  expect(autoAddons()).toBe(false)
  setAutoAddons(true)
  expect(store.get("switchyard.addons.auto")).toBe("on")
  expect(autoAddons()).toBe(true)
  setAutoAddons(false)
  expect(store.has("switchyard.addons.auto")).toBe(false)
  expect(autoAddons()).toBe(false)
})

it("holds the choice for the page when the browser refuses to store it", () => {
  refuse = true
  setAutoAddons(true)
  expect(autoAddons()).toBe(true)
  refuse = false
})
