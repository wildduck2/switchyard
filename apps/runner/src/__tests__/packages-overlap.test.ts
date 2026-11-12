import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { expect, it } from "bun:test"

import { findRoot } from "@switchyard/kit/fs"
import { loadProfiles } from "../profiles"

// every name the remove asks dpkg about is installed, so only the helper's own filtering decides
const INSTALLED = 'for a in "$@"; do case $a in -*) ;; *) echo "$a installed" ;; esac; done'

/** a folder of commands that log how they were called to $LOG, and print what `out` gives them */
function stubs(out: Record<string, string> = {}) {
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "sy-bin-"))
  for (const name of ["apt-get", "apt-mark", "dpkg-query"])
    fs.writeFileSync(path.join(bin, name), `#!/bin/sh\necho "${name} $*" >>"$LOG"\n${out[name] ?? ""}\n`, { mode: 0o755 })
  return bin
}

/** the helper, run as an add-on's install or remove with `cache` as its SANDBOX_CACHE; gives its stderr */
function helper(bin: string, state: string) {
  const l = loadProfiles(findRoot(import.meta.dir)).get("linux")
  if (!l) throw new Error("the linux profile is missing")
  const file = path.join(l.dir, l.profile.files ?? "", "usr/local/lib/sandbox/packages")
  // not in the state directory: the helper reads every file there as an add-on's claim
  const log = path.join(bin, "log")
  const run = (cache: string, ...args: string[]) => {
    const r = Bun.spawnSync(["sh", file, ...args], {
      env: { PATH: `${bin}:${process.env.PATH}`, SANDBOX_CACHE: cache, SANDBOX_PACKAGES_STATE: state, LOG: log },
      stdout: "pipe",
      stderr: "pipe",
    })
    expect(`${args[0]} ${r.exitCode}`).toBe(`${args[0]} 0`)
    return r.stderr.toString()
  }
  const calls = (word: string) =>
    fs
      .readFileSync(log, "utf8")
      .split("\n")
      .filter((x) => x.includes(word))
  return { run, calls }
}

const tmp = (name: string) => fs.mkdtempSync(path.join(os.tmpdir(), `sy-${name}-`))

it("leaves a package another add-on that is still on asked for too, and purges it once that add-on goes as well", () => {
  const bin = stubs({ "dpkg-query": INSTALLED })
  const state = tmp("state")
  const git = tmp("git")
  const tools = tmp("tools")
  const { run, calls } = helper(bin, state)
  const purged = () => calls(" purge -y ").map((x) => x.replace(/^.* --allow-change-held-packages /, ""))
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

it("takes its state folder, and the one it made it in, with the last add-on's claim", () => {
  const bin = stubs({ "dpkg-query": INSTALLED })
  const root = tmp("root")
  fs.mkdirSync(path.join(root, "lib"))
  const state = path.join(root, "lib/sandbox/packages")
  const git = tmp("git")
  const tools = tmp("tools")
  const { run } = helper(bin, state)
  try {
    run(git, "install", "gnupg")
    run(tools, "install", "tcpdump")
    run(tools, "remove", "tcpdump")
    expect(fs.readdirSync(state)).toEqual([path.basename(git)])
    run(git, "remove", "gnupg")
    // the clean test's list after the last add-on goes is the one from before the first came on
    expect(fs.readdirSync(path.join(root, "lib"))).toEqual([])
  } finally {
    for (const d of [bin, root, git, tools]) fs.rmSync(d, { recursive: true, force: true })
  }
})

it("autoremoves what only a Recommends still holds, since the install never followed one", () => {
  const bin = stubs({ "dpkg-query": INSTALLED })
  const state = tmp("state")
  const lab = tmp("lab")
  const { run, calls } = helper(bin, state)
  try {
    run(lab, "install", "openssh-server")
    run(lab, "remove", "openssh-server")
    // openssh-server pulls in openssh-client, which the base's git recommends: apt's default keeps it
    expect(calls(" autoremove ")).toEqual([expect.stringContaining("-o APT::AutoRemove::RecommendsImportant=false")])
  } finally {
    for (const d of [bin, state, lab]) fs.rmSync(d, { recursive: true, force: true })
  }
})

// apt marked adduser as pulled in, and a simulated purge of it takes what `others` adds
const ADDUSER = (others = "") => ({
  "dpkg-query": INSTALLED,
  "apt-mark": 'if [ "$1" = showauto ]; then echo adduser; fi',
  "apt-get": `case "$*" in *"-s purge adduser"*) echo "Purg adduser [3.153ubuntu1]"; ${others} ;; esac`,
})

it("purges the adduser a purged package pulled in, which apt's autoremove keeps", () => {
  const bin = stubs(ADDUSER())
  const state = tmp("state")
  const shell = tmp("shell")
  const { run, calls } = helper(bin, state)
  try {
    run(shell, "install", "plocate")
    run(shell, "remove", "plocate")
    // apt depends on base-passwd | adduser, and autoremove keeps every installed member of an or
    expect(calls(" purge -y -q adduser")).toHaveLength(1)
  } finally {
    for (const d of [bin, state, shell]) fs.rmSync(d, { recursive: true, force: true })
  }
})

it("leaves adduser when its purge would take another package, or an add-on still on asked for it", () => {
  const bin = stubs(ADDUSER('echo "Purg openssh-server [1:10.2p1-2ubuntu3.7]"'))
  const state = tmp("state")
  const shell = tmp("shell")
  const lab = tmp("lab")
  const { run, calls } = helper(bin, state)
  try {
    run(lab, "install", "openssh-server")
    run(shell, "install", "plocate")
    run(shell, "remove", "plocate")
    expect(calls(" purge -y -q adduser")).toEqual([])
  } finally {
    for (const d of [bin, state, shell, lab]) fs.rmSync(d, { recursive: true, force: true })
  }
  const bin2 = stubs(ADDUSER())
  const state2 = tmp("state")
  const users = tmp("users")
  const shell2 = tmp("shell")
  const h = helper(bin2, state2)
  try {
    h.run(users, "install", "adduser")
    h.run(shell2, "install", "plocate")
    h.run(shell2, "remove", "plocate")
    expect(h.calls(" purge -y -q adduser")).toEqual([])
  } finally {
    for (const d of [bin2, state2, users, shell2]) fs.rmSync(d, { recursive: true, force: true })
  }
})

it("takes the state folder when the last add-on's packages are gone already", () => {
  const bin = stubs({ "dpkg-query": 'for a in "$@"; do case $a in -*) ;; *) echo "$a not-installed" ;; esac; done' })
  const root = tmp("root")
  const state = path.join(root, "sandbox/packages")
  const git = tmp("git")
  const { run } = helper(bin, state)
  try {
    run(git, "install", "gnupg")
    run(git, "remove", "gnupg")
    expect(fs.readdirSync(root)).toEqual([])
  } finally {
    for (const d of [bin, root, git]) fs.rmSync(d, { recursive: true, force: true })
  }
})
