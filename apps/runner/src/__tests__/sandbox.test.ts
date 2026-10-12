import { expect, it } from "bun:test"

import { parseProfile } from "@switchyard/kit/profile"

import { startCommand } from "../sandbox"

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

it("starts a node's shell in $HOME", () => {
  expect(startCommand(p)).toBe("cd /root; if command -v 'bash' >/dev/null 2>&1; then exec 'bash' '-l'; else exec sh -l; fi")
})
