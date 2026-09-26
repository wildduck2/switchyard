export function mulberry32(seed: number) {
  let a = seed | 0
  return () => {
    a = (a + 0x6d2b79f5) | 0
    let t = Math.imul(a ^ (a >>> 15), 1 | a)
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
}

/** FNV-1a with a murmur3 finalizer, good spread for ring positions */
export function h32(s: string) {
  let h = 0x811c9dc5
  for (let i = 0; i < s.length; i++) {
    h ^= s.charCodeAt(i)
    h = Math.imul(h, 0x01000193)
  }
  h ^= h >>> 16
  h = Math.imul(h, 0x85ebca6b)
  h ^= h >>> 13
  h = Math.imul(h, 0xc2b2ae35)
  h ^= h >>> 16
  return h >>> 0
}

export const byNum = (a: number, b: number) => a - b
export const clamp = (v: number, lo: number, hi: number) => Math.max(lo, Math.min(hi, v))

/** quantile of an already sorted array */
export function quantile(sorted: number[], p: number) {
  if (!sorted.length) return Number.NaN
  return sorted[Math.min(sorted.length - 1, Math.floor(p * sorted.length))]
}

interface Keyed {
  t: number
  s: number
}
const before = (x: Keyed, y: Keyed) => x.t < y.t || (x.t === y.t && x.s < y.s)

/** binary min-heap ordered by time, then insertion order */
export class Heap<T extends Keyed> {
  private a: T[] = []
  get size() {
    return this.a.length
  }
  peek(): T | undefined {
    return this.a[0]
  }
  push(e: T) {
    const a = this.a
    a.push(e)
    let i = a.length - 1
    while (i > 0) {
      const p = (i - 1) >> 1
      if (before(a[p], e)) break
      a[i] = a[p]
      i = p
    }
    a[i] = e
  }
  pop(): T | undefined {
    const a = this.a
    const top = a[0]
    const last = a.pop()
    const n = a.length
    if (n && last) {
      let i = 0
      for (;;) {
        const l = 2 * i + 1
        if (l >= n) break
        const r = l + 1
        const c = r < n && before(a[r], a[l]) ? r : l
        if (!before(a[c], last)) break
        a[i] = a[c]
        i = c
      }
      a[i] = last
    }
    return top
  }
}
