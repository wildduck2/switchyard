/** The page's theme: light or dark, nothing else. index.html applies it before the first paint. */
export type Theme = "light" | "dark"

/** the saved choice, or the system's when none is saved */
export function initialTheme(saved: string | null, systemDark: boolean): Theme {
  return saved === "light" || saved === "dark" ? saved : systemDark ? "dark" : "light"
}

export const otherTheme = (t: Theme): Theme => (t === "dark" ? "light" : "dark")
