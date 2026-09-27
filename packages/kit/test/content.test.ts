import fs from "node:fs"
import path from "node:path"
import { describe, expect, it } from "bun:test"

import { checkCourse } from "../src/build"
import { dirFs, findRoot, readProfiles } from "../cli/fs"

describe("course content", () => {
  const repo = findRoot(import.meta.dir)
  const profiles = readProfiles(repo)
  for (const course of fs.readdirSync(path.join(repo, "courses"))) {
    const dir = path.join(repo, "courses", course)
    if (!fs.existsSync(path.join(dir, "course.yaml"))) continue
    it(`${course} compiles`, () => {
      expect(checkCourse(dirFs(dir), { folder: course, prefix: `courses/${course}`, profiles }).errors).toEqual([])
    })
  }
})
