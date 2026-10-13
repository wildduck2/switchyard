import { Badge } from "@/ui/badge"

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
