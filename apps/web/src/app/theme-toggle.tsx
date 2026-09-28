import { MonitorIcon, MoonIcon, SunIcon } from "lucide-react"
import { useEffect, useState } from "react"

import { Button } from "@/ui/button"

type Theme = "light" | "dark" | "system"

// index.html applies the saved theme before the first paint; no saved theme means system
const KEY = "theme"
const NEXT: Record<Theme, Theme> = { light: "dark", dark: "system", system: "light" }
const ICON = { light: SunIcon, dark: MoonIcon, system: MonitorIcon }
const systemDark = matchMedia("(prefers-color-scheme: dark)")

function saved(): Theme {
  try {
    const t = localStorage.getItem(KEY)
    return t === "light" || t === "dark" ? t : "system"
  } catch {
    return "system" // private mode
  }
}

function apply(t: Theme) {
  document.documentElement.classList.toggle("dark", t === "dark" || (t === "system" && systemDark.matches))
}

export function ThemeToggle() {
  const [theme, setTheme] = useState(saved)

  useEffect(() => {
    apply(theme)
    if (theme !== "system") return
    const follow = () => apply("system")
    systemDark.addEventListener("change", follow)
    return () => systemDark.removeEventListener("change", follow)
  }, [theme])

  // another tab changed it
  useEffect(() => {
    const sync = (e: StorageEvent) => e.key === KEY && setTheme(saved())
    window.addEventListener("storage", sync)
    return () => window.removeEventListener("storage", sync)
  }, [])

  const choose = (t: Theme) => {
    try {
      if (t === "system") localStorage.removeItem(KEY)
      else localStorage.setItem(KEY, t)
    } catch {
      /* private mode: it still applies for this visit */
    }
    setTheme(t)
  }

  const Icon = ICON[theme]
  const label = `Theme: ${theme}. Switch to ${NEXT[theme]}.`
  return (
    <Button variant="ghost" size="icon" onClick={() => choose(NEXT[theme])} aria-label={label} title={label}>
      <Icon />
    </Button>
  )
}
