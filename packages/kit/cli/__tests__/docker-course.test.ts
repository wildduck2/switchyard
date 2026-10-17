import { describe, expect, it } from "bun:test"
import path from "node:path"

import { checkCourse } from "../../src/build"
import { dirFs, findRoot, readProfiles } from "../fs"

const root = findRoot(import.meta.dir)
const dir = path.join(root, "courses/docker")

describe("the Docker course", () => {
  it("runs every module on Linux with Docker and its tools, except Docker Desktop's", () => {
    const { course, errors } = checkCourse(dirFs(dir), { folder: "docker", prefix: "courses/docker", profiles: readProfiles(root) })
    expect(errors).toEqual([])
    expect(course?.sandbox).toMatchObject({ profile: "linux", addons: ["docker", "docker-tools"] })
    const off = course?.modules.filter((m) => m.sandbox?.profile !== "linux" || m.sandbox.addons?.join() !== "docker,docker-tools")
    expect(off?.map((m) => [m.id, m.sandbox])).toEqual([["docker-desktop", null]])
    // compiling the whole course takes well past the 5 seconds a test is given by default
  }, 60_000)
})
