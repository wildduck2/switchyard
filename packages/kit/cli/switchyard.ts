#!/usr/bin/env bun
/**
 * switchyard check <course-dir>     compile and validate every lesson and exam of a course
 * switchyard new-course <id>        scaffold courses/<id> from the template
 */
import path from "node:path"

import { checkCourse } from "../src/build"
import { dirFs, findRoot, readProfiles } from "./fs"

const [cmd, arg] = process.argv.slice(2)
if (cmd === "check") {
  const dir = path.resolve(arg ?? ".")
  const root = findRoot(dir)
  const { course, errors } = checkCourse(dirFs(dir), { folder: path.basename(dir), prefix: path.relative(root, dir), profiles: readProfiles(root) })
  for (const e of errors) console.error(e)
  if (errors.length || !course) process.exit(1)
  const lessons = course.modules.flatMap((m) => m.lessons).filter((l) => l.ready).length
  console.log(`${course.id}: ${course.modules.length} modules, ${lessons} lessons OK`)
} else if (cmd === "new-course") {
  const { newCourse } = await import("./new-course")
  try {
    await newCourse(arg)
  } catch (e) {
    console.error((e as Error).message)
    process.exit(1)
  }
} else {
  console.error("usage: switchyard check <course-dir> | switchyard new-course <id>")
  process.exit(2)
}
