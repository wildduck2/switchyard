import { ArrowRightIcon, DownloadIcon, Trash2Icon, UploadIcon } from "lucide-react"
import { useRef, useState } from "react"

import { useScrollable } from "@/lib/use-scrollable"
import { Button } from "@/ui/button"
import { courses, examKey, lessonKey } from "@/content"
import { bestAttempt, progress, useProgress } from "@/progress/store"
import type { Course } from "@switchyard/kit/types"
import { Confirm } from "@/blocks/confirm"
import { ProgressRing, useCourseProgress } from "@/blocks/status"

function CourseStats({ course }: { course: Course }) {
  const p = useCourseProgress(course)
  const rows = useProgress((s) =>
    course.modules
      .filter((m) => m.lessons.some((l) => l.ready))
      .map((m) => {
        const ready = m.lessons.filter((l) => l.ready)
        const e = s.exams[examKey(course.id, m.id)]
        const best = e ? bestAttempt(e) : null
        let items = 0
        let assisted = 0
        for (const l of ready) {
          const st = s.lessons[lessonKey(course.id, m.id, l.id)]
          for (const it of Object.values(st?.items ?? {})) {
            if (it.ok) items++
            if (it.ok && it.assisted) assisted++
          }
        }
        return {
          id: m.id,
          title: m.title,
          done: ready.filter((l) => s.lessons[lessonKey(course.id, m.id, l.id)]?.completed).length,
          ready: ready.length,
          items,
          assisted,
          theory: best ? Math.round(best.score ?? 0) : null,
          attempts: e?.attempts.filter((a) => a.finished).length ?? 0,
          practical: e ? Object.values(e.practical).filter((x) => x.ok).length : 0,
          practicalPassed: !!e?.practicalPassedAt,
        }
      }),
  )
  const scroll = useScrollable<HTMLDivElement>("Progress by module", rows)
  return (
    <section className="flex flex-col gap-4 rounded-xl border bg-card p-5">
      <div className="flex items-center gap-4">
        <ProgressRing value={p.ready ? p.done / p.ready : 0} size={56} stroke={5}>
          {p.ready ? Math.round((p.done / p.ready) * 100) : 0}%
        </ProgressRing>
        <div>
          <h2 className="font-semibold">{course.title}</h2>
          <p className="text-sm text-muted-foreground">
            {p.done} of {p.ready} lessons done
          </p>
        </div>
      </div>
      <div
        {...scroll}
        className="overflow-x-auto rounded-lg border focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset focus-visible:outline-none"
      >
        <table className="w-full text-sm">
          <thead className="bg-muted/50 text-start text-xs text-muted-foreground">
            <tr>
              <th className="px-3 py-2 text-start font-medium">Module</th>
              <th className="px-3 py-2 text-end font-medium">Lessons</th>
              <th className="px-3 py-2 text-end font-medium">Answers right</th>
              <th className="px-3 py-2 text-end font-medium">Exam theory</th>
              <th className="px-3 py-2 text-end font-medium">Exam practical</th>
            </tr>
          </thead>
          <tbody className="tabular-nums">
            {rows.map((r) => (
              <tr key={r.id} className="border-t">
                <td className="px-3 py-2">
                  <a href={`#/learn/${course.id}/${r.id}`} className="hover:underline">
                    {r.title}
                  </a>
                </td>
                <td className="px-3 py-2 text-end">
                  {r.done}/{r.ready}
                </td>
                <td className="px-3 py-2 text-end">
                  {r.items}
                  {r.assisted > 0 && <span className="text-muted-foreground"> ({r.assisted} with help)</span>}
                </td>
                <td className="px-3 py-2 text-end">
                  {r.theory === null ? (
                    "–"
                  ) : (
                    <>
                      {r.theory}%<span className="text-muted-foreground">{` · ${r.attempts} ${r.attempts === 1 ? "try" : "tries"}`}</span>
                    </>
                  )}
                </td>
                <td className="px-3 py-2 text-end">{r.practicalPassed ? "Passed" : r.practical ? `${r.practical} done` : "–"}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
  )
}

export function ProgressPage() {
  const file = useRef<HTMLInputElement>(null)
  const [msg, setMsg] = useState("")
  return (
    <div className="mx-auto flex w-full max-w-4xl flex-col gap-6 px-5 py-10 md:px-8">
      <header className="flex flex-col gap-2">
        <h1 className="text-3xl font-semibold tracking-tight">Progress</h1>
        <p className="text-muted-foreground">Saved in this browser. Export it to move to another machine.</p>
      </header>
      {courses.map((c) => (
        <CourseStats key={c.id} course={c} />
      ))}
      <a href="#/review" className="group flex items-center justify-between gap-4 rounded-xl border px-5 py-4 transition-colors hover:bg-muted/40">
        <span className="flex flex-col">
          <span className="font-medium">Review missed questions</span>
          <span className="text-sm text-muted-foreground">Try again the questions you got wrong in lessons and exams.</span>
        </span>
        <ArrowRightIcon className="size-4 shrink-0 text-muted-foreground transition-transform group-hover:translate-x-0.5" />
      </a>
      <section className="flex flex-wrap items-center gap-2">
        <Button
          variant="outline"
          onClick={() => {
            const url = URL.createObjectURL(new Blob([progress.export()], { type: "application/json" }))
            const a = document.createElement("a")
            a.href = url
            a.download = "switchyard-progress.json"
            a.click()
            URL.revokeObjectURL(url)
          }}
        >
          <DownloadIcon />
          Export
        </Button>
        <Button variant="outline" onClick={() => file.current?.click()}>
          <UploadIcon />
          Import
        </Button>
        <input
          ref={file}
          type="file"
          accept="application/json"
          className="hidden"
          onChange={async (e) => {
            // React clears currentTarget once the handler yields, so keep the input
            const input = e.currentTarget
            const f = input.files?.[0]
            if (!f) return
            try {
              progress.import(await f.text())
              setMsg("Progress imported.")
            } catch (err) {
              setMsg((err as Error).message)
            }
            input.value = ""
          }}
        />
        <Confirm
          title="Erase all progress?"
          description="Lessons, answers and exam attempts in this browser are deleted. This cannot be undone."
          action="Erase"
          destructive
          onConfirm={() => progress.clear()}
        >
          <Button variant="ghost" className="text-destructive">
            <Trash2Icon />
            Erase everything
          </Button>
        </Confirm>
        {msg && <span className="text-sm text-muted-foreground">{msg}</span>}
      </section>
    </div>
  )
}
