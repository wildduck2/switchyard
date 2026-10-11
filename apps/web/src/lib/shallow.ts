/**
 * Whether two values are the same, or two objects whose keys hold the very same values. What a
 * store's selector returns is compared this way, so one that builds an object only re-renders
 * its component when a value in it changes.
 */
export function shallowEqual(a: unknown, b: unknown) {
  if (Object.is(a, b)) return true
  if (!a || !b || typeof a !== "object" || typeof b !== "object") return false
  const ka = Object.keys(a)
  const kb = Object.keys(b)
  return ka.length === kb.length && ka.every((k) => Object.is((a as Record<string, unknown>)[k], (b as Record<string, unknown>)[k]))
}
