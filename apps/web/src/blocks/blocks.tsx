import { BugIcon, InfoIcon, LightbulbIcon, TriangleAlertIcon } from "lucide-react"

import { cn } from "@/lib/utils"
import { type ItemPatch, progress, useProgress } from "@/progress/store"
import type { Block } from "@switchyard/kit/types"
import { Markdown } from "./markdown"
import { ChecklistBlock } from "./checklist"
import { Diagram } from "./diagram"
import { LessonFigure } from "./figure"
import { ExerciseBlock } from "./exercise"
import { CommandBlock, QuizBlock } from "./quiz"
import { TaskBlock } from "./task"

/**
 * duck-ui's Callout (@gentleduck/docs mdx-components/callout.tsx, on its Alert): a tinted card,
 * the icon beside a medium title, the text muted under it. Its info, warning and deprecated
 * tones are the note, warning and mistakes here; tips take the same pattern in green.
 */
const CALLOUT = {
  note: {
    icon: InfoIcon,
    title: "Note",
    cls: "border-sky-300/80 bg-gradient-to-br from-cyan-50 to-sky-50 text-sky-950 dark:border-sky-900 dark:from-cyan-950/35 dark:to-sky-950/30 dark:text-sky-100 [&_svg]:text-sky-600 dark:[&_svg]:text-sky-300",
  },
  tip: {
    icon: LightbulbIcon,
    title: "Tip",
    cls: "border-emerald-300/80 bg-gradient-to-br from-emerald-50 to-green-50 text-emerald-950 dark:border-emerald-900 dark:from-emerald-950/35 dark:to-green-950/30 dark:text-emerald-100 [&_svg]:text-emerald-600 dark:[&_svg]:text-emerald-300",
  },
  warning: {
    icon: TriangleAlertIcon,
    title: "Careful",
    cls: "border-yellow-300/80 bg-gradient-to-br from-yellow-50 to-amber-50 text-yellow-950 dark:border-yellow-900 dark:from-yellow-950/35 dark:to-amber-950/30 dark:text-yellow-100 [&_svg]:text-yellow-600 dark:[&_svg]:text-yellow-300",
  },
  mistakes: {
    icon: BugIcon,
    title: "Common mistakes",
    cls: "border-rose-300/85 bg-gradient-to-br from-rose-50 to-pink-50 text-rose-950 dark:border-rose-900 dark:from-rose-950/40 dark:to-pink-950/30 dark:text-rose-100 [&_svg]:text-rose-600 dark:[&_svg]:text-rose-300",
  },
}

function Callout({ tone, title, md }: { tone: keyof typeof CALLOUT; title?: string; md: string }) {
  const c = CALLOUT[tone]
  return (
    <div
      role="note"
      className={cn(
        "not-prose relative my-6 grid w-full grid-cols-[calc(var(--spacing)*4)_1fr] items-start gap-x-3 gap-y-0.5 rounded-lg border px-4 py-3 text-sm",
        c.cls,
      )}
    >
      <c.icon className="row-span-2 size-4 shrink-0 translate-y-0.5" />
      <p className="col-start-2 min-h-4 font-medium tracking-tight">{title ?? c.title}</p>
      <Markdown className="col-start-2 text-sm text-muted-foreground [&_p:not(:first-child)]:mt-2 [&_p]:leading-relaxed [&>:first-child]:mt-0 [&>:last-child]:mb-0">
        {md}
      </Markdown>
    </div>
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
          case "figure":
            return <LessonFigure key={i} figure={b.figure} caption={b.caption} />
          case "quiz":
            return <QuizBlock key={b.id} item={b} state={items?.[b.id]} onResult={record(b.id)} />
          case "command":
            return <CommandBlock key={b.id} item={b} state={items?.[b.id]} onResult={record(b.id)} />
          case "task":
            return <TaskBlock key={b.id} item={b} state={items?.[b.id]} onResult={record(b.id)} />
          case "exercise":
            return <ExerciseBlock key={b.id} item={b} state={items?.[b.id]} onResult={record(b.id)} draft={`${lessonKey}/${b.id}`} />
          case "checklist":
            return <ChecklistBlock key={b.id} item={b} state={items?.[b.id]} onResult={record(b.id)} />
          default:
            return null
        }
      })}
    </>
  )
}
