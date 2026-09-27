import { ListChecksIcon } from "lucide-react"
import { useState } from "react"

import { Checkbox } from "@/ui/checkbox"
import type { ItemState } from "@/progress/store"
import type { ChecklistItem } from "@switchyard/kit/types"
import { ItemFrame, statusOf } from "./item-frame"
import { InlineMarkdown, Markdown } from "./markdown"

/** things the learner does outside the sandbox and ticks off; done when every entry is ticked */
export function ChecklistBlock({
  item,
  state,
  onResult,
  kind = "Checklist",
}: {
  item: ChecklistItem
  state?: ItemState
  onResult: (r: { ok: boolean; answer: string[]; self: true }) => void
  kind?: string
}) {
  const [ticked, setTicked] = useState<string[]>(() => (Array.isArray(state?.answer) ? (state.answer as string[]) : []))
  const toggle = (id: string, on: boolean) => {
    const next = on ? [...new Set([...ticked, id])] : ticked.filter((x) => x !== id)
    setTicked(next)
    onResult({ ok: item.items.every((i) => next.includes(i.id)), answer: next, self: true })
  }
  return (
    <ItemFrame icon={ListChecksIcon} kind={`${kind} · self-checked`} title={item.title} status={statusOf(state)} self id={`item-${item.id}`}>
      {item.intro && <Markdown className="text-[15px]">{item.intro}</Markdown>}
      <ul className="flex flex-col gap-2.5">
        {item.items.map((i) => (
          <li key={i.id} className="flex items-start gap-3">
            <Checkbox id={`${item.id}-${i.id}`} checked={ticked.includes(i.id)} onCheckedChange={(v) => toggle(i.id, v === true)} className="mt-1" />
            <label htmlFor={`${item.id}-${i.id}`} className="text-[15px] leading-7">
              <InlineMarkdown>{i.text}</InlineMarkdown>
            </label>
          </li>
        ))}
      </ul>
    </ItemFrame>
  )
}
