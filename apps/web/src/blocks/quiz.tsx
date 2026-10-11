import { CheckIcon, CornerDownLeftIcon, HelpCircleIcon, LightbulbIcon, TerminalSquareIcon, XIcon } from "lucide-react"
import { useMemo, useState } from "react"

import { cn } from "@/lib/utils"
import { Button } from "@/ui/button"
import { Collapse } from "@/ui/collapse"
import { correctIndexes, gradeCommand, gradeQuiz, seededOrder } from "@switchyard/kit/grading"
import type { ItemState } from "@/progress/store"
import type { CommandItem, QuizItem } from "@switchyard/kit/types"
import { Feedback, ItemFrame, statusOf } from "./item-frame"
import { InlineMarkdown, Markdown } from "./markdown"

interface ItemProps<T> {
  item: T
  state?: ItemState
  onResult: (r: { ok: boolean; answer?: unknown; assisted?: boolean }) => void
}

/**
 * Options of a quiz question. `order` is the display order (indexes into item.options).
 * reveal "all" marks every correct option and wrong picks; "mine" only marks what was picked.
 */
export function OptionList({
  item,
  order,
  selected,
  onToggle,
  reveal,
  disabled,
}: {
  item: QuizItem
  order: number[]
  selected: number[]
  onToggle: (i: number) => void
  reveal?: "all" | "mine"
  disabled?: boolean
}) {
  return (
    <div role={item.multiple ? "group" : "radiogroup"} className="flex flex-col gap-2">
      {order.map((i, pos) => {
        const o = item.options[i]
        const on = selected.includes(i)
        const good = (reveal === "all" && o.correct) || (reveal === "mine" && on && o.correct)
        const bad = !!reveal && on && !o.correct
        return (
          <div key={i} className="flex flex-col">
            {/* biome-ignore lint/a11y/useAriaPropsSupportedByRole: the role is checkbox or radio, and both take aria-checked */}
            <button
              type="button"
              role={item.multiple ? "checkbox" : "radio"}
              aria-checked={on}
              disabled={disabled}
              onClick={() => onToggle(i)}
              className={cn(
                "group/opt flex w-full items-start gap-3 rounded-lg border px-3 py-2.5 text-start text-sm transition-all duration-200",
                "hover:border-foreground/25 hover:bg-accent/40 focus-visible:ring-2 focus-visible:ring-ring/50 focus-visible:outline-none disabled:cursor-default",
                on && !reveal && "border-foreground/40 bg-accent/60",
                good && "border-success/50 bg-success/5",
                bad && "border-destructive/50 bg-destructive/5",
                reveal && !good && !bad && "opacity-70",
              )}
            >
              <span
                className={cn(
                  "flex size-6 shrink-0 items-center justify-center border text-xs font-semibold text-muted-foreground transition-colors",
                  item.multiple ? "rounded-md" : "rounded-full",
                  on && !reveal && "border-primary bg-primary text-primary-foreground",
                  good && "border-success bg-success text-white",
                  bad && "border-destructive bg-destructive text-white",
                )}
                aria-hidden
              >
                {good ? <CheckIcon className="size-3.5" /> : bad ? <XIcon className="size-3.5" /> : String.fromCharCode(65 + pos)}
              </span>
              <InlineMarkdown nested className="min-w-0 flex-1 leading-6">
                {o.text}
              </InlineMarkdown>
            </button>
            {o.why && (
              <Collapse open={!!reveal && (reveal === "all" ? on || o.correct : on)}>
                <p className="ms-11 mt-1 text-xs text-muted-foreground">{o.why}</p>
              </Collapse>
            )}
          </div>
        )
      })}
    </div>
  )
}

export function QuizBlock({ item, state, onResult }: ItemProps<QuizItem>) {
  const order = useMemo(() => (item.shuffle ? seededOrder(item.options.length, item.id) : item.options.map((_, i) => i)), [item])
  const solved = !!state?.ok
  const [selected, setSelected] = useState<number[]>(() => (solved ? correctIndexes(item) : []))
  const [checked, setChecked] = useState<boolean | null>(null)

  const toggle = (i: number) => {
    if (checked !== null || solved) return
    setSelected((s) => (item.multiple ? (s.includes(i) ? s.filter((x) => x !== i) : [...s, i]) : [i]))
  }
  const check = () => {
    const ok = gradeQuiz(item, selected)
    setChecked(ok)
    onResult({ ok, answer: selected })
  }
  const reveal = solved || checked === true
  const showWrong = checked === false

  return (
    <ItemFrame icon={HelpCircleIcon} kind="Check your understanding" status={statusOf(state, showWrong)} id={`item-${item.id}`}>
      <div className="flex flex-col gap-1">
        <InlineMarkdown className="text-[15px] leading-7 font-medium">{item.question}</InlineMarkdown>
        {item.multiple && <span className="text-xs text-muted-foreground">Select all that apply.</span>}
      </div>
      <OptionList item={item} order={order} selected={selected} onToggle={toggle} reveal={reveal ? "all" : showWrong ? "mine" : undefined} disabled={reveal} />
      {showWrong && (
        <Feedback ok={false}>
          <p className="font-medium">Not quite.</p>
          <p className="text-muted-foreground">
            {item.multiple ? "Some of your choices are off, or one is missing." : "Read the marked answer's note, then try again."}
          </p>
        </Feedback>
      )}
      {reveal && item.explain && (
        <Feedback ok>
          <div className="flex gap-2">
            <LightbulbIcon className="mt-0.5 size-4 shrink-0 text-success" />
            <Markdown className="text-sm">{item.explain}</Markdown>
          </div>
        </Feedback>
      )}
      {!reveal && (
        <div className="flex items-center gap-2">
          {showWrong ? (
            <Button
              variant="outline"
              onClick={() => {
                setChecked(null)
                setSelected([])
              }}
            >
              Try again
            </Button>
          ) : (
            <Button onClick={check} disabled={!selected.length}>
              Check answer
            </Button>
          )}
        </div>
      )}
    </ItemFrame>
  )
}

export function CommandBlock({ item, state, onResult }: ItemProps<CommandItem>) {
  const solved = !!state?.ok
  const [value, setValue] = useState(() => (solved && typeof state?.answer === "string" ? state.answer : ""))
  const [result, setResult] = useState<boolean | null>(null)
  const [fails, setFails] = useState(0)
  const [shown, setShown] = useState(false)

  const check = () => {
    if (!value.trim()) return
    const ok = gradeCommand(item, value)
    setResult(ok)
    if (!ok) setFails((f) => f + 1)
    onResult({ ok, answer: value.trim(), assisted: shown || undefined })
  }

  return (
    <ItemFrame icon={TerminalSquareIcon} kind="Type the command" status={statusOf(state, result === false)} assisted={state?.assisted} id={`item-${item.id}`}>
      <InlineMarkdown className="text-[15px] leading-7 font-medium">{item.question}</InlineMarkdown>
      <form
        className="flex items-center gap-2"
        onSubmit={(e) => {
          e.preventDefault()
          check()
        }}
      >
        <label
          className={cn(
            "flex h-10 min-w-0 flex-1 items-center gap-2 rounded-lg border bg-background px-3 font-mono text-sm transition-colors focus-within:ring-2 focus-within:ring-ring/40",
            (solved || result === true) && "border-success/50",
            result === false && "border-destructive/50",
          )}
        >
          <span className="text-success select-none">$</span>
          <input
            value={value}
            onChange={(e) => {
              setValue(e.currentTarget.value)
              setResult(null)
            }}
            readOnly={solved}
            spellCheck={false}
            autoCapitalize="off"
            autoComplete="off"
            placeholder={item.placeholder ?? "docker …"}
            className="min-w-0 flex-1 bg-transparent outline-none placeholder:text-muted-foreground/60"
            aria-label="Your command"
          />
          {!solved && <CornerDownLeftIcon className="size-3.5 text-muted-foreground" />}
        </label>
        {!solved && (
          <Button type="submit" disabled={!value.trim()}>
            Check
          </Button>
        )}
      </form>
      {result === false && (
        <Feedback ok={false}>
          <p className="font-medium">That is not it yet.</p>
          <p className="text-muted-foreground">Check the flag names and their order: options go before the image or container name.</p>
        </Feedback>
      )}
      {(solved || result === true) && (
        <Feedback ok>
          <p className="font-medium">Correct.</p>
          {item.explain && <Markdown className="text-sm text-muted-foreground">{item.explain}</Markdown>}
          {item.accept.length > 1 && (
            <p className="mt-1 text-xs text-muted-foreground">
              Also accepted:{" "}
              {item.accept
                .filter((a) => a !== value.trim())
                .slice(0, 3)
                .map((a, i) => (
                  <code key={i} className="me-1.5 rounded bg-muted px-1 py-0.5 font-mono">
                    {a}
                  </code>
                ))}
            </p>
          )}
        </Feedback>
      )}
      {!solved && result !== true && fails >= 2 && item.accept[0] && (
        <div className="text-sm">
          {shown ? (
            <p className="text-muted-foreground">
              One accepted answer: <code className="rounded bg-muted px-1.5 py-0.5 font-mono text-foreground">{item.accept[0]}</code>. Type it to continue.
            </p>
          ) : (
            <Button variant="link" className="h-auto px-0" onClick={() => setShown(true)}>
              Show an accepted answer
            </Button>
          )}
        </div>
      )}
    </ItemFrame>
  )
}
