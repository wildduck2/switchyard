import { afterEach, beforeEach, describe, expect, it } from "bun:test"
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { check, commands } from "../coverage"

// a course of two modules in a scratch dir, never the real one
const COURSE = `id: fixture
modules:
  - id: getting-started
    lessons:
      - id: what-linux-is
  - id: interfaces-and-configuration
    lessons:
      - id: names-and-hosts
`

const COVERAGE = `# What of Linux this course covers

## LPIC objectives, item by item

| Objective | Item | Module | Lesson |
| --- | --- | --- | --- |
| 109.2 Persistent network configuration | \`/etc/hosts\` | \`interfaces-and-configuration\` | \`names-and-hosts\` |
| 109.2 Persistent network configuration | \`hostnamectl\` | \`interfaces-and-configuration\` | \`names-and-hosts\` |
| 103.1 Work on the command line | \`uname\` | \`getting-started\` | \`what-linux-is\` |

## Commands in the base image

| Package | Commands | Module or exclusion |
| --- | --- | --- |
| \`coreutils-from-gnu\` | \`ls\` | \`getting-started\` |
| \`old-name\` | \`ip\` | \`interfaces-and-configuration\` |
| \`perl-base\` | \`perl\` | out of scope: a language runtime or its tooling |

The end.
`

let root: string

beforeEach(() => {
  root = mkdtempSync(join(tmpdir(), "coverage-"))
  writeFileSync(join(root, "course.yaml"), COURSE)
  writeFileSync(join(root, "coverage.md"), COVERAGE)
  mkdirSync(join(root, "modules", "interfaces-and-configuration"), { recursive: true })
})

afterEach(() => rmSync(root, { recursive: true, force: true }))

function lesson(text: string) {
  writeFileSync(join(root, "modules", "interfaces-and-configuration", "names-and-hosts.md"), text)
}

function inventory(text: string): string {
  const file = join(root, "inventory.txt")
  writeFileSync(file, text)
  return file
}

describe("check", () => {
  it("names an item its lesson never mentions, and nothing once it does", () => {
    lesson("Set the name with `hostnamectl hostname lab1`.\n")
    expect(check(root, "interfaces-and-configuration")).toEqual(["109.2: /etc/hosts"])
    lesson("Set the name with `hostnamectl hostname lab1`, then add it to `/etc/hosts`.\n")
    expect(check(root, "interfaces-and-configuration")).toEqual([])
  })

  it("names every item of a lesson not written yet", () => {
    expect(check(root, "getting-started")).toEqual(["103.1: uname"])
  })
})

describe("commands", () => {
  it("refuses a program with no row, names it, and leaves the table as it was", () => {
    const r = commands(root, inventory("coreutils-from-gnu: ls\niproute2: ip\nnewpkg: newprog\n"))
    expect(r.problems).toEqual(["no row: newpkg: newprog"])
    expect(readFileSync(join(root, "coverage.md"), "utf8")).toBe(COVERAGE)
  })

  it("rewrites the table from the inventory, each program keeping its row's module", () => {
    const r = commands(root, inventory("perl-base: perl\ngnu-coreutils: gnuls\niproute2: ip\ncoreutils-from-gnu: ls\n"))
    expect(r.problems).toEqual([])
    expect(r.summary).toBe("commands 3 (+1 gnu* names), mapped 2, excluded 1")
    const text = readFileSync(join(root, "coverage.md"), "utf8")
    expect(text).toContain(
      [
        "| Package | Commands | Module or exclusion |",
        "| --- | --- | --- |",
        "| `coreutils-from-gnu` | `ls` | `getting-started` |",
        "| `iproute2` | `ip` | `interfaces-and-configuration` |",
        "| `perl-base` | `perl` | out of scope: a language runtime or its tooling |",
        "",
        "The end.",
      ].join("\n"),
    )
    expect(text).not.toContain("old-name")
  })

  it("keeps the row of a program no node has yet under a heading of its own, until an inventory has it", () => {
    const r = commands(root, inventory("coreutils-from-gnu: ls\niproute2: ip\n"))
    expect(r.problems).toEqual([])
    expect(r.summary).toBe("commands 2 (+0 gnu* names), mapped 2, excluded 0; 1 no node has yet")
    const waiting = readFileSync(join(root, "coverage.md"), "utf8")
    expect(waiting).toContain("| `iproute2` | `ip` | `interfaces-and-configuration` |\n\nThe end.\n")
    expect(waiting.slice(waiting.indexOf("## Commands no node has yet"))).toContain(
      "| --- | --- | --- |\n| `perl-base` | `perl` | out of scope: a language runtime or its tooling |",
    )
    commands(root, inventory("coreutils-from-gnu: ls\niproute2: ip\nperl-base: perl\n"))
    const back = readFileSync(join(root, "coverage.md"), "utf8")
    expect(back).not.toContain("## Commands no node has yet")
    expect(back).toContain("| `perl-base` | `perl` | out of scope: a language runtime or its tooling |\n\nThe end.")
  })

  it("refuses a program with two owners, and a module the course does not have", () => {
    writeFileSync(
      join(root, "coverage.md"),
      COVERAGE.replace("| `perl-base` |", "| `coreutils-from-gnu` | `ls` | `files-and-directories` |\n| `iproute2` | `ss` | `networking` |\n| `perl-base` |"),
    )
    const r = commands(root, inventory("coreutils-from-gnu: ls\niproute2: ip ss\nperl-base: perl\n"))
    expect(r.problems).toEqual(["two rows: ls (`getting-started`, `files-and-directories`)", "no such module: networking (ss)"])
  })
})
