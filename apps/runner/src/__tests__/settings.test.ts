import { afterEach, expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { dropUnknown, fileStore } from "../settings"

let dir = ""
afterEach(() => {
  if (dir) fs.rmSync(dir, { recursive: true, force: true })
  dir = ""
})
const file = () => {
  dir ||= fs.mkdtempSync(path.join(os.tmpdir(), "sy-settings-"))
  return path.join(dir, "switchyard", "settings.json")
}
const write = (f: string, text: string) => {
  fs.mkdirSync(path.dirname(f), { recursive: true })
  fs.writeFileSync(f, text)
}

it("reads a missing file as nothing wanted", () => {
  expect(fileStore(file()).load()).toEqual({})
})
it("saves the wanted sets beside the file's other keys, readable by the learner only", () => {
  const f = file()
  write(f, '{ "theme": "dark" }')
  fileStore(f).save({ linux: ["docker"] })
  expect(JSON.parse(fs.readFileSync(f, "utf8"))).toEqual({ theme: "dark", addons: { linux: ["docker"] } })
  expect(fs.statSync(f).mode & 0o777).toBe(0o600)
  expect(fileStore(f).load()).toEqual({ linux: ["docker"] })
})
it("a broken file reads as nothing wanted, and the next save mends it", () => {
  const f = file()
  for (const text of ["{ not json", "[]", '{ "addons": [] }', '{ "addons": "docker" }']) {
    write(f, text)
    expect(fileStore(f).load()).toEqual({})
  }
  write(f, '{ "addons": { "linux": "rust", "docker": ["x"] } }')
  expect(fileStore(f).load()).toEqual({ docker: ["x"] })
  write(f, "{ not json")
  fileStore(f).save({ linux: ["rust"] })
  expect(JSON.parse(fs.readFileSync(f, "utf8"))).toEqual({ addons: { linux: ["rust"] } })
})
it("drops profiles and add-ons the repo no longer has, and repeats", () => {
  const profiles = new Map([["linux", { addons: [{ addon: { name: "docker" } }, { addon: { name: "rust" } }] }]])
  expect(dropUnknown({ linux: ["rust", "go", "docker", "rust"], debian: ["rust"] }, profiles)).toEqual({ linux: ["docker", "rust"] })
  expect(dropUnknown({ linux: ["go"] }, profiles)).toEqual({})
})
