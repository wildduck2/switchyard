import type { TermAs } from "@switchyard/kit/protocol"

import { cn } from "@/lib/utils"
import { TAB_CLASS, TAB_ON } from "./dock-tabs"

const CHOICES: { as: TermAs; label: string }[] = [
  { as: "user", label: "User" },
  { as: "root", label: "Admin" },
]

/** the dock's User/Admin switch: whose shell its terminal is, the profile's user's or root's */
export function TerminalUser({ user, as, onPick }: { user: string; as: TermAs; onPick: (as: TermAs) => void }) {
  return (
    <fieldset aria-label="Terminal account" className="me-1 flex items-center gap-0.5 rounded-md bg-muted/60 p-0.5">
      {CHOICES.map((c) => (
        <button
          key={c.as}
          type="button"
          aria-pressed={as === c.as}
          title={`A terminal as ${c.as === "root" ? "root" : user}`}
          onClick={() => onPick(c.as)}
          className={cn(TAB_CLASS, as === c.as && TAB_ON)}
        >
          {c.label}
        </button>
      ))}
    </fieldset>
  )
}
