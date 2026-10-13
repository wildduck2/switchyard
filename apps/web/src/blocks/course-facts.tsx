import { BookOpenIcon, ClockIcon, LayersIcon, SignalIcon, TerminalSquareIcon } from "lucide-react"

import { Badge } from "@/ui/badge"

/**
 * What a course is, as badges a glance takes in: its level, its modules and lessons, about how
 * long it takes, and the sandbox it runs in.
 */
export function CourseFacts({ level, modules, lessons, hours, sandbox }: { level: string; modules: number; lessons: string; hours: number; sandbox: string }) {
  const facts = [
    { icon: SignalIcon, text: level },
    { icon: LayersIcon, text: `${modules} module${modules === 1 ? "" : "s"}` },
    { icon: BookOpenIcon, text: lessons },
    { icon: ClockIcon, text: `~${Math.max(1, Math.round(hours))} h` },
    { icon: TerminalSquareIcon, text: sandbox },
  ]
  return (
    <ul aria-label="About this course" className="flex flex-wrap gap-1.5">
      {facts.map(({ icon: Icon, text }) => (
        <li key={text} className="max-w-full">
          {/* a long one, such as the sandbox's name on a phone, wraps rather than losing its ends */}
          <Badge variant="outline" size="sm" className="max-w-full justify-start whitespace-normal text-start font-normal text-muted-foreground tabular-nums">
            <Icon aria-hidden="true" />
            {text}
          </Badge>
        </li>
      ))}
    </ul>
  )
}
