import fs from "node:fs"
import path from "node:path"
import { describe, expect, it } from "bun:test"

import { compileCourse, compileExam, compileLesson, expandIncludes } from "../src/compiler"

describe("course content", () => {
  const root = path.resolve(import.meta.dir, "../../../courses")
  for (const course of fs.readdirSync(root)) {
    const cdir = path.join(root, course)
    const mdir = path.join(cdir, "modules")
    it(`${course} compiles`, async () => {
      const { DIAGRAM_NAMES: names } = await import(path.join(cdir, "diagrams/names.ts"))
      const lessons = new Map<string, { minutes: number }>()
      const exams = new Set<string>()
      for (const m of fs.readdirSync(mdir, { withFileTypes: true })) {
        if (!m.isDirectory()) continue
        for (const f of fs.readdirSync(path.join(mdir, m.name))) {
          if (!f.endsWith(".md") && f !== "exam.yaml") continue
          const full = path.join(mdir, m.name, f)
          const src = expandIncludes(fs.readFileSync(full, "utf8"), full, (p) => fs.readFileSync(p, "utf8"))
          if (f.endsWith(".md")) {
            const l = compileLesson(src, f, { diagrams: names })
            expect(l.id).toBe(f.replace(/\.md$/, ""))
            lessons.set(`${m.name}/${l.id}`, { minutes: l.minutes })
          } else if (f === "exam.yaml") {
            const e = compileExam(src, f)
            expect(e.questions.length).toBeGreaterThanOrEqual(e.draw)
            exams.add(m.name)
          }
        }
      }
      const outline = compileCourse(fs.readFileSync(path.join(cdir, "course.yaml"), "utf8"), "course.yaml", lessons, exams)
      expect(outline.id).toBe(course)
      // every lesson file is listed in the outline
      const listed = new Set(outline.modules.flatMap((m) => m.lessons.map((l) => `${m.id}/${l.id}`)))
      for (const k of lessons.keys()) expect(listed.has(k), `${k} is missing from course.yaml`).toBe(true)
    })
  }
})
