import { expect, it } from "bun:test"

import { parseProfile } from "@switchyard/kit/profile"

import { startCommand } from "../sandbox"

const p = parseProfile(
  `
name: rust
title: Rust
description: Rust and an editor.
base: debian:trixie-slim
entrypoint: [sleep, infinity]
shell: [bash, -l]
workdir: /root/lab
editor: [nvim]
ready: { run: rustc --version }
reset: "true"
`,
  "p.yaml",
)

it("starts a node's shell in $HOME", () => {
  expect(startCommand(p)).toBe("cd /root; if command -v 'bash' >/dev/null 2>&1; then exec 'bash' '-l'; else exec sh -l; fi")
})

it("starts the editor in its folder, or in the workdir when the folder is gone", () => {
  expect(startCommand(p, { folder: "/root/lab/it's" })).toBe("cd '/root/lab/it'\\''s' 2>/dev/null || cd '/root/lab' 2>/dev/null || cd /root; exec 'nvim'")
  expect(startCommand(p, {})).toBe("cd '/root/lab' 2>/dev/null || cd /root; exec 'nvim'")
})
