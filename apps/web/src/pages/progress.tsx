import { ChevronDownIcon, DownloadIcon, Trash2Icon, UploadIcon } from "lucide-react"
import { useRef, useState } from "react"

import { useScrollable } from "@/lib/use-scrollable"
import { Button } from "@/ui/button"
import { Collapse } from "@/ui/collapse"
import { examKey, lessonKey } from "@/content"
import { bestAttempt, progress, useProgress } from "@/progress/store"
import { study } from "@/study/store"
import { makeBackup, splitBackup } from "@/app/backup"
import type { Course } from "@switchyard/kit/types"
import { Confirm } from "@/blocks/confirm"
import { CourseIcon } from "@/blocks/course-icon"
import { ProgressBar, useCourseProgress, useEnrolledCourses } from "@/blocks/status"
import { PAGE } from "@/blocks/page"
import { Marker } from "@/blocks/marker"
import { cn } from "@/lib/utils"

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
  // collapsed by default: a course's module table is long, so the shelf reads as a list of courses
  // with their progress, and a course opens to its module-by-module breakdown
  const [open, setOpen] = useState(false)
  return (
    <section className="overflow-hidden rounded-2xl border bg-card">
      <button
        type="button"
        onClick={() => setOpen((o) => !o)}
        aria-expanded={open}
        className="flex w-full flex-col gap-3 p-6 text-start transition-colors hover:bg-muted/30"
      >
        <div className="flex flex-wrap items-center justify-between gap-x-3 gap-y-1">
          <h2 className="flex items-center gap-2 text-lg font-semibold tracking-tight">
            <CourseIcon icon={course.icon} brand className="size-5" />
            {course.title}
          </h2>
          <span className="flex items-center gap-2 text-sm text-muted-foreground tabular-nums">
            {p.done} of {p.ready} lessons done
            <ChevronDownIcon className={cn("size-4 transition-transform duration-200", open && "rotate-180")} />
          </span>
        </div>
        <ProgressBar value={p.ready ? p.done / p.ready : 0} label={`${course.title} progress`} />
      </button>
      <Collapse open={open}>
        <div
          {...scroll}
          className="mx-6 mb-6 overflow-x-auto rounded-lg border focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset focus-visible:outline-none"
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
      </Collapse>
    </section>
  )
}

export function ProgressPage() {
  const file = useRef<HTMLInputElement>(null)
  const [msg, setMsg] = useState("")
  const mine = useEnrolledCourses()
  return (
    <div className={cn(PAGE, "flex flex-1 flex-col gap-8 py-10")}>
      <header className="flex flex-col gap-3">
        <h1 className="text-4xl font-extrabold tracking-tight text-balance md:text-5xl">
          Your <Marker>progress</Marker>
        </h1>
        <p className="max-w-2xl text-lg leading-7 text-muted-foreground">
          Every lesson you finish, answer you get right and exam you sit, kept in this browser alongside your study notes, bookmarks and highlights. Export it
          to carry all of it to another machine.
        </p>
      </header>

      {/* sits just under the header, with the footer anchoring the foot of the page */}
      <div className="flex flex-1 flex-col gap-8">
        {mine.length === 0 ? (
          <section className="flex flex-col items-start gap-2 rounded-2xl border border-dashed p-6">
            <p className="font-medium">No courses yet.</p>
            <p className="text-sm text-muted-foreground">
              <a href="#/" className="font-medium text-foreground underline-offset-4 hover:underline">
                Pick one from the catalog
              </a>{" "}
              and your progress in it shows up here.
            </p>
          </section>
        ) : (
          <div className="flex flex-col gap-6">
            {mine.map((c) => (
              <CourseStats key={c.id} course={c} />
            ))}
          </div>
        )}

        <section className="flex flex-col gap-3 border-t pt-6">
          <h2 className="text-xs font-semibold tracking-[0.14em] text-muted-foreground uppercase">Your data</h2>
          <div className="flex flex-wrap items-center gap-2">
            <Button
              variant="outline"
              onClick={() => {
                const url = URL.createObjectURL(new Blob([makeBackup(progress.export(), study.export())], { type: "application/json" }))
                const a = document.createElement("a")
                a.href = url
                a.download = "switchyard-backup.json"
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
                  const parts = splitBackup(await f.text())
                  if (!parts.progress && !parts.study) throw new Error("Not a Switchyard backup file")
                  if (parts.progress) progress.import(parts.progress)
                  if (parts.study) study.import(parts.study)
                  setMsg("Imported.")
                } catch (err) {
                  setMsg((err as Error).message)
                }
                input.value = ""
              }}
            />
            <Confirm
              title="Erase all progress?"
              description="Lessons, answers and exam attempts in this browser are deleted, along with your study notes, bookmarks and highlights. This cannot be undone."
              action="Erase"
              destructive
              onConfirm={() => {
                progress.clear()
                study.clear()
              }}
            >
              <Button variant="ghost" className="text-destructive">
                <Trash2Icon />
                Erase everything
              </Button>
            </Confirm>
            {msg && <span className="text-sm text-muted-foreground">{msg}</span>}
          </div>
        </section>
      </div>
    </div>
  )
}
