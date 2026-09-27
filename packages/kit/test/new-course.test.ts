import { afterEach, expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { newCourse } from "../cli/new-course"
import { dirFs, readProfiles } from "../cli/fs"
import { checkCourse } from "../src/build"

const repo = path.resolve(import.meta.dir, "../../..")
let tmp = ""
afterEach(() => {
  if (tmp) fs.rmSync(tmp, { recursive: true, force: true })
})

it("scaffolds a course that passes check, and refuses bad or taken ids", async () => {
  tmp = fs.mkdtempSync(path.join(os.tmpdir(), "sy-"))
  fs.mkdirSync(path.join(tmp, "courses"))
  fs.cpSync(path.join(repo, "sandboxes"), path.join(tmp, "sandboxes"), { recursive: true })
  const dir = await newCourse("git-basics", { root: tmp, log: () => {} })
  const { errors, course } = checkCourse(dirFs(dir), { folder: "git-basics", prefix: "courses/git-basics", profiles: readProfiles(tmp) })
  expect(errors).toEqual([])
  expect(course).toMatchObject({ id: "git-basics", title: "Git Basics", status: "draft", sandbox: null })
  expect(JSON.parse(fs.readFileSync(path.join(dir, "package.json"), "utf8")).name).toBe("@switchyard/course-git-basics")
  expect(newCourse("git-basics", { root: tmp, log: () => {} })).rejects.toThrow(/already exists/)
  expect(newCourse("Bad_Id", { root: tmp, log: () => {} })).rejects.toThrow(/lowercase/)
})
