export function fmtMs(v: number): [string, string] {
  if (!Number.isFinite(v)) return ["–", "ms"]
  if (v < 1000) return [String(Math.round(v)), "ms"]
  return [(v / 1000).toFixed(2), "s"]
}

export const memLabel = (mib: number) => (mib >= 1024 ? `${mib / 1024}Gi` : `${mib}Mi`)

export const pct = (v: number, digits = 0) => `${(v * 100).toFixed(digits)}%`
