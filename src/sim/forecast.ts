import type { ForecastPoint } from "./types"

/**
 * Forecast the request rate for the next `horizon` seconds from 1-second
 * buckets. With at least one full season of history it uses a seasonal-naive
 * model scaled by recent level; before that, Holt's linear trend. The band is
 * built from the spread of recent residuals.
 */
export function forecast(history: number[], tNow: number, season: number, horizon: number): ForecastPoint[] {
  const n = history.length
  if (n < 5) return []
  const smooth = (i: number) => {
    let s = 0
    let k = 0
    for (let j = Math.max(0, i - 2); j <= Math.min(n - 1, i + 2); j++) {
      s += history[j]
      k++
    }
    return s / k
  }
  const out: ForecastPoint[] = []
  const recent = history.slice(Math.max(0, n - 30))
  const mean = recent.reduce((a, b) => a + b, 0) / recent.length

  if (season > 0 && n >= season + 12) {
    const k = 10
    let a = 0
    let b = 0
    for (let i = n - k; i < n; i++) {
      a += history[i]
      b += history[i - season]
    }
    const ratio = b > 0 ? Math.min(2, Math.max(0.5, a / b)) : 1
    // residuals of the same model one season back
    let sq = 0
    let cnt = 0
    for (let i = Math.max(season, n - 30); i < n; i++) {
      const e = history[i] - smooth(i - season) * ratio
      sq += e * e
      cnt++
    }
    const sd = Math.sqrt(sq / Math.max(1, cnt))
    for (let h = 1; h <= horizon; h++) {
      const src = n - season + h - 1
      const base = src < n ? smooth(src) : history[n - 1]
      const v = Math.max(0, base * ratio)
      const w = 1.64 * sd * Math.sqrt(1 + h / 15) + 0.04 * v
      out.push({ t: tNow + h * 1000, v, lo: Math.max(0, v - w), hi: v + w })
    }
    return out
  }

  // Holt's linear method
  const alpha = 0.3
  const beta = 0.1
  let level = history[0]
  let trend = 0
  let sq = 0
  for (let i = 1; i < n; i++) {
    const pred = level + trend
    const e = history[i] - pred
    if (i > n - 30) sq += e * e
    const prev = level
    level = alpha * history[i] + (1 - alpha) * (level + trend)
    trend = beta * (level - prev) + (1 - beta) * trend
  }
  const sd = Math.sqrt(sq / Math.min(30, n - 1))
  for (let h = 1; h <= horizon; h++) {
    const v = Math.max(0, level + trend * h)
    const w = 1.64 * sd * Math.sqrt(1 + h / 10) + 0.04 * Math.max(v, mean)
    out.push({ t: tNow + h * 1000, v, lo: Math.max(0, v - w), hi: v + w })
  }
  return out
}
