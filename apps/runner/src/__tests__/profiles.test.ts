import { expect, it } from "bun:test"
import path from "node:path"

import { findProfileRoot, findRoot } from "@switchyard/kit/fs"
import { loadProfiles, profileHash } from "../profiles"

it("hashes the recipe and the files", () => {
  const d = loadProfiles(findRoot(import.meta.dir)).get("docker")
  if (!d) throw new Error("the docker profile is missing")
  expect(d.hash).toMatch(/^[0-9a-f]{12}$/)
  expect(d.files.find((f) => f.name === "usr/local/bin/sandbox-dockerd")?.mode).toBe(0o755)
  expect(d.files.find((f) => f.name === "etc/profile.d/switchyard.sh")?.mode).toBe(0o644)
  expect(profileHash(d.profile, d.files)).toBe(d.hash)
  const changed = [...d.files.slice(1), { ...d.files[0], content: new TextEncoder().encode("x") }]
  expect(profileHash(d.profile, changed)).not.toBe(d.hash)
  expect(profileHash({ ...d.profile, prepare: "echo" }, d.files)).not.toBe(d.hash)
  expect(
    profileHash(
      d.profile,
      d.files.map((f, i) => (i === 0 ? { ...f, mode: 0o600 } : f)),
    ),
  ).not.toBe(d.hash)
})

it("loads the rust profile, with its editor and the grading helpers", () => {
  const r = loadProfiles(findRoot(import.meta.dir)).get("rust")
  if (!r) throw new Error("the rust profile is missing")
  expect(r.profile.editor).toEqual(["nvim"])
  expect(r.profile.workdir).toBe("/root/lab")
  for (const b of ["sy-test", "sy-build", "sy-lint", "sy-run"]) expect(r.files.find((f) => f.name === `usr/local/bin/${b}`)?.mode).toBe(0o755)
  expect(r.files.some((f) => f.name === "root/.config/nvim/init.lua")).toBe(true)
})

it("run from source, reads the checkout's profiles, never a copy a build left in the package", () => {
  // what src/index.ts resolves; the bundle in dist/ finds the copy build.ts puts beside it
  expect(findProfileRoot(path.join(import.meta.dir, ".."))).toBe(findRoot(import.meta.dir))
})
