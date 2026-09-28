import { expect, it } from "bun:test"

import { findRoot } from "@switchyard/kit/fs"
import { loadProfiles, profileHash } from "../src/profiles"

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
