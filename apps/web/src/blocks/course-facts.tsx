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

/** green where a beginner can start, amber from the middle, red where the course expects practice */
const TONES = [
  ["beginner", "border-success/35 bg-success/10 text-success"],
  ["intermediate", "border-warning/50 bg-warning/15 text-foreground"],
  ["advanced", "border-destructive/35 bg-destructive/10 text-destructive"],
] as const

/**
 * The colour for a level. A course's level reads as a range — Beginner to advanced — and the
 * colour answers the question people actually have of it: can I start here?
 */
export function levelTone(level: string) {
  const l = level.toLowerCase()
  return TONES.find(([k]) => l.startsWith(k))?.[1] ?? "border-border bg-muted text-muted-foreground"
}

export function LevelBadge({ level, className }: { level: string; className?: string }) {
  return (
    <Badge variant="outline" size="sm" className={cn("font-medium", levelTone(level), className)}>
      {level}
    </Badge>
  )
}
