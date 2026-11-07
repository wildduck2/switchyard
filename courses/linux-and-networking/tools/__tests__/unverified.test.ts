import { afterEach, beforeEach, describe, expect, it } from "bun:test"
import { mkdtempSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { check, listed } from "../unverified"

// a course of one module in a scratch dir, never the real one
const course = (status: string) => `id: fixture
status: ${status}
modules:
  - id: boot
    lessons:
      - id: grub
      - id: sysv-init
`

describe("the list of lessons whose output has not been run", () => {
  let dir: string
  beforeEach(() => {
    dir = mkdtempSync(join(tmpdir(), "unverified-"))
  })
  afterEach(() => rmSync(dir, { recursive: true, force: true }))

  const write = (status: string, manifest: string) => {
    writeFileSync(join(dir, "course.yaml"), course(status))
    writeFileSync(join(dir, "unverified.md"), manifest)
  }

  it("reads the module/lesson lines and nothing else", () => {
    expect(listed("# Heading\n\nSome prose.\n\n- boot/grub\n- boot/sysv-init: why\n")).toEqual(["boot/grub", "boot/sysv-init"])
  })

  it("lets a draft have lessons on the list", () => {
    write("draft", "- boot/grub\n")
    expect(check(dir)).toEqual([])
  })

  it("refuses to publish while a lesson is on the list, and names it", () => {
    write("published", "- boot/grub\n")
    expect(check(dir)).toEqual(["status is published but boot/grub has not been run"])
  })

  it("lets the course publish once the list is empty", () => {
    write("published", "# Nothing left\n")
    expect(check(dir)).toEqual([])
  })

  it("refuses a line naming a lesson the course does not have", () => {
    write("draft", "- boot/grubb\n")
    expect(check(dir)).toEqual(["unverified.md names boot/grubb, which is not in course.yaml"])
  })
})

it("holds for the course itself", () => {
  expect(check(join(import.meta.dir, "..", ".."))).toEqual([])
})
