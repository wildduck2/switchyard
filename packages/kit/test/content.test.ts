import fs from "node:fs"
import path from "node:path"
import { describe, expect, it } from "bun:test"

import { findRoot, readProfiles } from "../cli/fs"
import { compileCourse, compileExam, compileLesson, expandIncludes, type LessonHead, lessonHead } from "../src/compiler"

describe("course content", () => {
  const repo = findRoot(import.meta.dir)
  const root = path.join(repo, "courses")
  const profiles = readProfiles(repo)
  for (const course of fs.readdirSync(root)) {
    const cdir = path.join(root, course)
    const mdir = path.join(cdir, "modules")
    it(`${course} compiles`, async () => {
      const { DIAGRAM_NAMES: names } = await import(path.join(cdir, "diagrams/names.ts"))
      const read = (full: string) => expandIncludes(fs.readFileSync(full, "utf8"), full, (p) => fs.readFileSync(p, "utf8"))
      const files = new Map<string, string>()
      const heads = new Map<string, LessonHead>()
      const exams = new Map<string, string>()
      for (const m of fs.readdirSync(mdir, { withFileTypes: true })) {
        if (!m.isDirectory()) continue
        for (const f of fs.readdirSync(path.join(mdir, m.name))) {
          const full = path.join(mdir, m.name, f)
          if (f === "exam.yaml") exams.set(m.name, full)
          else if (f.endsWith(".md")) {
            const key = `${m.name}/${f.slice(0, -3)}`
            files.set(key, full)
            heads.set(key, lessonHead(fs.readFileSync(full, "utf8"), f))
          }
        }
      }
      const outline = compileCourse(fs.readFileSync(path.join(cdir, "course.yaml"), "utf8"), "course.yaml", heads, new Set(exams.keys()), profiles)
      expect(outline.id).toBe(course)
      // every lesson file is listed in the outline
      const refs = new Map<string, (typeof outline.modules)[number]["lessons"][number]>(outline.modules.flatMap((m) => m.lessons.map((l) => [`${m.id}/${l.id}`, l])))
      for (const k of files.keys()) expect(refs.has(k), `${k} is missing from course.yaml`).toBe(true)
      for (const [key, full] of files) {
        const l = compileLesson(read(full), path.basename(full), { diagrams: names, sandbox: refs.get(key)?.sandbox })
        expect(l.id).toBe(key.split("/")[1])
      }
      for (const m of outline.modules) {
        const file = exams.get(m.id)
        if (!file) continue
        const e = compileExam(read(file), "exam.yaml", { sandbox: m.sandbox })
        expect(e.questions.length).toBeGreaterThanOrEqual(e.draw)
      }
    })
  }
})
