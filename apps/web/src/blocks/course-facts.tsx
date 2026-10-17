import { Badge } from "@/ui/badge"
import { cn } from "@/lib/utils"
import type { Course } from "@switchyard/kit/types"

/** about how long a whole course takes, in hours, from the minutes its lessons claim */
export function courseHours(course: Course) {
  const minutes = course.modules.flatMap((m) => m.lessons).reduce((a, l) => a + (l.minutes ?? 0), 0)
  return Math.max(1, Math.round(minutes / 60))
}

/** how big a course is: its lessons, and about how long they take */
export function CourseFacts({ lessons, hours }: { lessons: string; hours: number }) {
  return (
    <ul aria-label="About this course" className="flex flex-wrap gap-1.5">
      {[lessons, `~${Math.max(1, Math.round(hours))} h`].map((text) => (
        <li key={text}>
          <Badge variant="secondary" size="sm" className="font-normal tabular-nums">
            {text}
          </Badge>
        </li>
      ))}
    </ul>
  )
}

/** the levels, easiest first: green where a beginner can start, red where the course expects practice */
const LEVELS = [
  { key: "beginner", color: "var(--success)" },
  { key: "intermediate", color: "var(--warning)" },
  { key: "advanced", color: "var(--destructive)" },
] as const

/**
 * The levels a course covers: the first one its level names, the last one, and everything between
 * them — so Beginner to advanced is all three, and a level nobody planned for is none of them.
 */
export function levelSpan(level: string) {
  const l = level.toLowerCase()
  const named = LEVELS.flatMap((x, i) => (l.includes(x.key) ? [i] : []))
  if (named.length === 0) return []
  return LEVELS.slice(named[0], named[named.length - 1] + 1).map((x) => x.key)
}

/**
 * The badge's fill for a level. A course's level reads as a range — Beginner to advanced — and the
 * badge answers the question people actually have of it, can I start here, by beginning in the
 * colour of the level they can join at and fading to the one it ends in. A single level is the
 * same gradient with one colour at both ends, so every badge is built the same way.
 */
export function levelFill(level: string) {
  const span = levelSpan(level)
  if (span.length === 0) return undefined
  const color = (key: string) => LEVELS.find((x) => x.key === key)!.color
  const ends = span.length === 1 ? [span[0], span[0]] : span
  const stops = ends.map((key, i) => `color-mix(in oklab, ${color(key)} 16%, transparent) ${(i / (ends.length - 1)) * 100}%`)
  return {
    backgroundImage: `linear-gradient(100deg, ${stops.join(", ")})`,
    borderColor: `color-mix(in oklab, ${color(span[0])} 40%, var(--border))`,
  }
}

export function LevelBadge({ level, className }: { level: string; className?: string }) {
  const fill = levelFill(level)
  return (
    <Badge
      variant="outline"
      size="sm"
      style={fill}
      className={cn("font-medium", fill ? "text-foreground" : "text-muted-foreground", className)}
    >
      {level}
    </Badge>
  )
}
