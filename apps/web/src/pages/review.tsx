import { CheckCircle2Icon, ChevronDownIcon, LoaderIcon } from "lucide-react"
import { Fragment, useEffect, useState } from "react"

import { courses, fetchExam, fetchLesson } from "@/content"
import { examsToLoad, lessonsToLoad, missedInExam, missedInLesson, type ReviewItem } from "@/progress/review"
import { type ItemState, progress } from "@/progress/store"
import { CommandBlock, QuizBlock } from "@/blocks/quiz"
import { InlineMarkdown } from "@/blocks/markdown"
import { PAGE } from "@/blocks/page"
import { Marker } from "@/blocks/marker"
import { Collapse } from "@/ui/collapse"
import { cn } from "@/lib/utils"

/** course, module and lesson position of a key, so the list reads in course order */
function place(key: string) {
  const [c, m, l] = key.split("/")
  const ci = courses.findIndex((x) => x.id === c)
  const course = courses[ci]
  const mi = course?.modules.findIndex((x) => x.id === m) ?? -1
  const module = course?.modules[mi]
  const li = l ? (module?.lessons.findIndex((x) => x.id === l) ?? -1) : Number.MAX_SAFE_INTEGER
  return { course, module, lesson: l ? module?.lessons[li] : undefined, rank: [ci, mi, li] }
}

const byPlace = (a: ReviewItem, b: ReviewItem) => {
  const pa = place(a.key).rank
  const pb = place(b.key).rank
  return pa[0] - pb[0] || pa[1] - pb[1] || pa[2] - pb[2]
}

/** what to review, read once: items answered right stay on screen until the next visit */
function useReviewList() {
  const [list, setList] = useState<ReviewItem[] | null>(null)
  useEffect(() => {
    const s = progress.get()
    let alive = true
    Promise.all([
      ...lessonsToLoad(s).map(async (k) => {
        const l = await fetchLesson(k)
        return l ? missedInLesson(k, l, s) : []
      }),
      ...examsToLoad(s).map(async (k) => {
        const e = await fetchExam(k)
        return e ? missedInExam(k, e, s) : []
      }),
    ])
      .then((r) => alive && setList(r.flat().sort(byPlace)))
      .catch(() => alive && setList([]))
    return () => {
      alive = false
    }
  }, [])
  return list
}

function Practice({ r, onRight }: { r: ReviewItem; onRight: () => void }) {
  // practice answers live here only; the lesson and exam results stay as they were
  const [state, setState] = useState<ItemState>()
  const onResult = (res: { ok: boolean; answer?: unknown; assisted?: boolean }) => {
    setState((p) => ({ ok: res.ok || !!p?.ok, tries: (p?.tries ?? 0) + 1, answer: res.answer, assisted: res.assisted || p?.assisted, at: Date.now() }))
    if (!res.ok || res.assisted) return
    if (r.source === "lesson") progress.markReviewed(r.key, r.item.id)
    else progress.markExamReviewed(r.key, r.item.id)
    onRight()
  }
  return r.item.kind === "quiz" ? (
    <QuizBlock item={r.item} state={state} onResult={onResult} />
  ) : (
    <CommandBlock item={r.item} state={state} onResult={onResult} />
  )
}

/**
 * One missed question as a disclosure: a thin bar with the prompt and where it came from, the
 * practice folded away until it is opened. A whole list of these reads as a list, not a wall of
 * expanded questions, and a right answer leaves a check on the bar.
 */
function ReviewRow({ r, onRight }: { r: ReviewItem; onRight: () => void }) {
  const [open, setOpen] = useState(false)
  const [solved, setSolved] = useState(false)
  const p = place(r.key)
  const where = r.source === "lesson" && p.lesson ? p.lesson.title : "Module exam"
  const href = r.source === "lesson" ? `#/learn/${r.key}` : `#/learn/${r.key}/exam`
  return (
    <section className="overflow-hidden rounded-xl border bg-card">
      <button
        type="button"
        onClick={() => setOpen((o) => !o)}
        aria-expanded={open}
        className="flex w-full items-center gap-3 px-4 py-3 text-start transition-colors hover:bg-muted/40"
      >
        <span className="flex min-w-0 flex-1 flex-col gap-0.5">
          <span className="block truncate text-sm font-medium">
            <InlineMarkdown>{r.item.question}</InlineMarkdown>
          </span>
          <span className="truncate text-xs text-muted-foreground">
            {where} · {r.why}
          </span>
        </span>
        {solved && <CheckCircle2Icon className="size-4 shrink-0 text-success" aria-label="Answered right" />}
        <ChevronDownIcon className={cn("size-4 shrink-0 text-muted-foreground transition-transform duration-200", open && "rotate-180")} />
      </button>
      <Collapse open={open}>
        <div className="flex flex-col gap-3 border-t px-4 py-4">
          <Practice
            r={r}
            onRight={() => {
              setSolved(true)
              onRight()
            }}
          />
          <a href={href} className="text-xs text-muted-foreground underline-offset-4 hover:text-foreground hover:underline">
            {r.source === "lesson" ? "Open the lesson" : "Open the exam"}
          </a>
        </div>
      </Collapse>
    </section>
  )
}

export function ReviewPage() {
  const list = useReviewList()
  const [right, setRight] = useState(0)

  let lastModule: string | undefined
  return (
    <div className={cn(PAGE, "flex flex-1 flex-col gap-6 py-10")}>
      <header className="flex flex-col gap-3">
        <h1 className="text-4xl font-extrabold tracking-tight text-balance md:text-5xl">
          Your <Marker>review</Marker>
        </h1>
        <p className="max-w-2xl text-lg leading-7 text-muted-foreground">
          Questions you missed in lessons and exams. Answer one right here and it leaves the list; your lesson and exam results do not change.
        </p>
      </header>

      {/* fills the space under the header: the empty and loading states sit centred, a real list runs from the top */}
      <div className="flex flex-1 flex-col justify-center gap-6">
        {list === null ? (
          <p className="flex items-center gap-2 text-sm text-muted-foreground">
            <LoaderIcon className="size-4 animate-spin" />
            Gathering your questions…
          </p>
        ) : list.length === 0 ? (
          <section className="flex flex-col items-start gap-3 rounded-2xl border border-dashed p-6">
            <CheckCircle2Icon className="size-5 text-success" />
            <p className="font-medium">Nothing to review.</p>
          </section>
        ) : (
          <>
            <p className="text-sm text-muted-foreground tabular-nums">
              {right} of {list.length} answered right
            </p>
            <div className="flex flex-col gap-3">
              {list.map((r) => {
                const p = place(r.key)
                const heading = p.module && p.module.id !== lastModule ? p.module : undefined
                lastModule = p.module?.id ?? lastModule
                const n = p.course && p.module ? p.course.modules.indexOf(p.module) + 1 : 0
                return (
                  <Fragment key={`${r.key}#${r.item.id}`}>
                    {heading && (
                      <h2 className="mt-3 text-xs font-semibold tracking-[0.14em] text-muted-foreground uppercase first:mt-0">{`Module ${n} · ${heading.title}`}</h2>
                    )}
                    <ReviewRow r={r} onRight={() => setRight((x) => x + 1)} />
                  </Fragment>
                )
              })}
            </div>
          </>
        )}
      </div>
    </div>
  )
}
