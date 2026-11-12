import { expect, it } from "bun:test"

import { parseProfile } from "@switchyard/kit/profile"

import { MIRROR, shellExec, startCommand } from "../sandbox"

const p = parseProfile(
  `
name: rust
title: Rust
description: Rust.
base: debian:trixie-slim
entrypoint: [sleep, infinity]
shell: [bash, -l]
workdir: /root/lab
ready: { run: rustc --version }
reset: "true"
`,
  "p.yaml",
)

it("starts a node's shell in the account's home", () => {
  expect(startCommand(p, "/root")).toBe("cd '/root'; if command -v 'bash' >/dev/null 2>&1; then exec 'bash' '-l'; else exec sh -l; fi")
})

it("opens a terminal as its account, in its home, with what a login sets", () => {
  const e = shellExec(p, { user: "learner", home: "/home/learner" }, "abc")
  expect(e).toMatchObject({ Tty: true, AttachStdin: true, User: "learner", WorkingDir: "/home/learner" })
  expect(e.Env).toEqual(["TERM=xterm-256color", "LANG=C.UTF-8", "HOME=/home/learner", "USER=learner", "LOGNAME=learner", "SWITCHYARD_SESSION=abc"])
  expect(e.Cmd).toEqual(["sh", "-c", startCommand(p, "/home/learner")])
})

it("opens a lesson's shell only when /etc/shells lists it, and the profile's shell when not", () => {
  const cmd = startCommand(p, "/home/learner", "zsh")
  expect(cmd).toContain(`s=$(command -v 'zsh')`)
  expect(cmd).toContain(`grep -qxF "$s" /etc/shells`)
  expect(cmd.endsWith(startCommand(p, "/home/learner").replace(/^cd '\/home\/learner'; /, ""))).toBe(true)
  expect(shellExec(p, { user: "learner", home: "/home/learner" }, "abc", "zsh").Cmd).toEqual(["sh", "-c", cmd])
})

it("pins the Docker Hub cache's registry image by its digest, so a start never pulls a newer one", () => {
  expect(MIRROR.image).toMatch(/^ghcr\.io\/distribution\/distribution:3@sha256:[0-9a-f]{64}$/)
})
