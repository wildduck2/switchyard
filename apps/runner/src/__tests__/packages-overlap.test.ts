import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { expect, it } from "bun:test"

import { findRoot } from "@switchyard/kit/fs"
import { loadProfiles } from "../profiles"

/** a folder of commands that log how they were called to $LOG, and print what `out` gives them */
function stubs(out: Record<string, string> = {}) {
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "sy-bin-"))
  for (const name of ["apt-get", "apt-mark", "dpkg-query"])
    fs.writeFileSync(path.join(bin, name), `#!/bin/sh\necho "${name} $*" >>"$LOG"\n${out[name] ?? ""}\n`, { mode: 0o755 })
  return bin
}

it("leaves a package another add-on that is still on asked for too, and purges it once that add-on goes as well", () => {
  const l = loadProfiles(findRoot(import.meta.dir)).get("linux")
  if (!l) throw new Error("the linux profile is missing")
  const helper = path.join(l.dir, l.profile.files ?? "", "usr/local/lib/sandbox/packages")
  // every name the remove asks dpkg about is installed, so only the helper's own filtering decides
  const bin = stubs({ "dpkg-query": 'for a in "$@"; do case $a in -*) ;; *) echo "$a installed" ;; esac; done' })
  const state = fs.mkdtempSync(path.join(os.tmpdir(), "sy-state-"))
  const git = fs.mkdtempSync(path.join(os.tmpdir(), "sy-git-"))
  const tools = fs.mkdtempSync(path.join(os.tmpdir(), "sy-tools-"))
  // not in the state directory: the helper reads every file there as an add-on's claim
  const log = path.join(bin, "log")
  const run = (cache: string, ...args: string[]) => {
    const r = Bun.spawnSync(["sh", helper, ...args], {
      env: { PATH: `${bin}:${process.env.PATH}`, SANDBOX_CACHE: cache, SANDBOX_PACKAGES_STATE: state, LOG: log },
      stdout: "pipe",
      stderr: "pipe",
    })
    expect(`${args[0]} ${r.exitCode}`).toBe(`${args[0]} 0`)
    return r.stderr.toString()
  }
  const purged = () =>
    fs
      .readFileSync(log, "utf8")
      .split("\n")
      .filter((x) => x.includes(" purge -y "))
      .map((x) => x.replace(/^.* --allow-change-held-packages /, ""))
  try {
    // the Git add-on and the Docker-tools one both install OpenSSH, which is the overlap apt cannot
    // see: it knows only that something asked for the package, not which add-on
    run(git, "install", "gnupg", "openssh-client")
    run(tools, "install", "openssh-client", "tcpdump", "skopeo=1.21.0~pre1-2build1")
    const said = run(tools, "remove", "openssh-client", "tcpdump")
    expect(purged()).toEqual(["tcpdump"])
    expect(said).toContain("openssh-client")
    // with Docker-tools off, the Git add-on's own remove is free to take it
    run(git, "remove", "gnupg", "openssh-client")
    expect(purged()).toEqual(["tcpdump", "gnupg openssh-client"])
  } finally {
    for (const d of [bin, state, git, tools]) fs.rmSync(d, { recursive: true, force: true })
  }
})
