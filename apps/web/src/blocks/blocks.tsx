import { BugIcon, InfoIcon, LightbulbIcon, TriangleAlertIcon } from "lucide-react"

import { cn } from "@/lib/utils"
import { type ItemPatch, progress, useProgress } from "@/progress/store"
import type { Block } from "@switchyard/kit/types"
import { Markdown } from "./markdown"
import { ChecklistBlock } from "./checklist"
import { Diagram } from "./diagram"
import { ExerciseBlock } from "./exercise"
import { CommandBlock, QuizBlock } from "./quiz"
import { TaskBlock } from "./task"

const CALLOUT = {
  note: {
    icon: InfoIcon,
    title: "Note",
    cls: "border-[color-mix(in_oklab,var(--info)_35%,var(--border))] bg-[color-mix(in_oklab,var(--info)_6%,var(--card))]",
    icls: "text-[var(--info)]",
  },
  tip: { icon: LightbulbIcon, title: "Tip", cls: "border-success/30 bg-success/5", icls: "text-success" },
  warning: { icon: TriangleAlertIcon, title: "Careful", cls: "border-warning/40 bg-warning/5", icls: "text-warning" },
  mistakes: { icon: BugIcon, title: "Common mistakes", cls: "border-destructive/25 bg-destructive/[0.04]", icls: "text-destructive" },
}

export function Callout({ tone, title, md }: { tone: keyof typeof CALLOUT; title?: string; md: string }) {
  const c = CALLOUT[tone]
  return (
    <aside className={cn("not-prose my-6 flex gap-3 rounded-xl border px-4 py-3.5", c.cls)}>
      <c.icon className={cn("mt-1 size-4 shrink-0", c.icls)} />
      <div className="min-w-0 flex-1">
        <p className="mb-1 text-sm font-semibold">{title ?? c.title}</p>
        <Markdown className="text-sm text-foreground/85 [&_li]:leading-6 [&_p]:leading-6">{md}</Markdown>
      </div>
    </aside>
  )
}

/** render a lesson's blocks, wiring gradable items to progress under `lessonKey` */
export function Blocks({ blocks, lessonKey, onItem }: { blocks: Block[]; lessonKey: string; onItem?: () => void }) {
  const items = useProgress((s) => s.lessons[lessonKey]?.items)
  const record = (id: string) => (r: ItemPatch) => {
    progress.record(lessonKey, id, r)
    onItem?.()
  }
  return (
    <>
      {blocks.map((b, i) => {
        switch (b.kind) {
          case "markdown":
            return <Markdown key={i}>{b.md}</Markdown>
          case "callout":
            return <Callout key={i} tone={b.tone} title={b.title} md={b.md} />
          case "diagram":
            return <Diagram key={i} course={lessonKey.split("/")[0]} name={b.name} caption={b.caption} />
          case "quiz":
            return <QuizBlock key={b.id} item={b} state={items?.[b.id]} onResult={record(b.id)} />
          case "command":
            return <CommandBlock key={b.id} item={b} state={items?.[b.id]} onResult={record(b.id)} />
          case "task":
            return <TaskBlock key={b.id} item={b} state={items?.[b.id]} onResult={record(b.id)} />
          case "exercise":
            return <ExerciseBlock key={b.id} item={b} state={items?.[b.id]} onResult={record(b.id)} />
          case "checklist":
            return <ChecklistBlock key={b.id} item={b} state={items?.[b.id]} onResult={record(b.id)} />
          default:
            return null
        }
      })}
    </>
  )
}
