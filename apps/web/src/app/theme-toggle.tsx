import { MoonIcon, SunIcon } from "lucide-react"
import { useEffect, useState } from "react"

import { Button } from "@/ui/button"
import { initialTheme, otherTheme, type Theme } from "./theme"

// index.html applies the saved theme before the first paint; with none saved, the system's
const KEY = "theme"

function saved(): Theme {
  let t: string | null = null
  try {
    t = localStorage.getItem(KEY)
  } catch {
    /* private mode */
  }
  return initialTheme(t, matchMedia("(prefers-color-scheme: dark)").matches)
}

export function ThemeToggle({ size = "icon" }: { size?: "icon" | "icon-sm" }) {
  const [theme, setTheme] = useState(saved)

  useEffect(() => {
    document.documentElement.classList.toggle("dark", theme === "dark")
  }, [theme])

  // another tab changed it
  useEffect(() => {
    const sync = (e: StorageEvent) => e.key === KEY && setTheme(saved())
    window.addEventListener("storage", sync)
    return () => window.removeEventListener("storage", sync)
  }, [])

  const choose = (t: Theme) => {
    try {
      localStorage.setItem(KEY, t)
    } catch {
      /* private mode: it still applies for this visit */
    }
    setTheme(t)
  }

  const Icon = theme === "dark" ? MoonIcon : SunIcon
  const label = `Switch to the ${otherTheme(theme)} theme`
  return (
    <Button variant="ghost" size={size} onClick={() => choose(otherTheme(theme))} aria-label={label} title={label}>
      <Icon />
    </Button>
  )
}
