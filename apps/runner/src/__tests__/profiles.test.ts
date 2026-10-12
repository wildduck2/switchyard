import { expect, it } from "bun:test"
import fs from "node:fs"
import path from "node:path"

import { findProfileRoot, findRoot } from "@switchyard/kit/fs"
import type { PrepareStage, Profile } from "@switchyard/kit/profile"
import { type LoadedProfile, loadProfiles, profileHash } from "../profiles"
import { stagesOf } from "../stages"
import { cleanRepos, linuxOf, STAGED, stagedRepo } from "./addon-repo"

/** the profile's prepare as one script: its stages' scripts, in order */
const prepareScript = (p: Profile) => (typeof p.prepare === "string" ? p.prepare : p.prepare.map((s) => s.run).join("\n"))

/** `sh -n`: the exit status and what it said, or "0" for a script that parses */
const syntax = (args: string[]) => {
  const r = Bun.spawnSync(["sh", "-n", ...args], { stdout: "pipe", stderr: "pipe" })
  return `${r.exitCode} ${r.stderr.toString().trim()}`.trim()
}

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

it("run from source, reads the checkout's profiles, never a copy a build left in the package", () => {
  // what src/index.ts resolves; the bundle in dist/ finds the copy build.ts puts beside it
  expect(findProfileRoot(path.join(import.meta.dir, ".."))).toBe(findRoot(import.meta.dir))
})

const get = (m: Map<string, LoadedProfile>, name: string) => {
  const lp = m.get(name)
  if (!lp) throw new Error(`the ${name} profile is missing`)
  return lp
}

it("hashes the volumes a profile keeps, and leaves a profile without any as it was", () => {
  const d = get(loadProfiles(findRoot(import.meta.dir)), "docker")
  expect(profileHash({ ...d.profile, volumes: ["/var/lib/docker"] }, d.files)).not.toBe(d.hash)
  expect(profileHash({ ...d.profile, volumes: [] }, d.files)).toBe(d.hash)
})

it("hashes a staged prepare by its stages, and refuses a stage that copies in a file the profile does not have", () => {
  try {
    const lp = linuxOf(stagedRepo())
    expect(profileHash(lp.profile, lp.files)).toBe(lp.hash)
    const [system, editor, tidy] = lp.profile.prepare as PrepareStage[]
    expect(profileHash({ ...lp.profile, prepare: [system, { ...editor, run: "echo other" }, tidy] }, lp.files)).not.toBe(lp.hash)
    expect(profileHash({ ...lp.profile, prepare: [system, { ...editor, files: [] }, tidy] }, lp.files)).not.toBe(lp.hash)
    expect(() => stagedRepo({ linux: STAGED.replace("sandbox/get]", "sandbox/gte]") })).toThrow(
      "the editor stage copies in usr/local/lib/sandbox/gte, which is not in the profile's files",
    )
    expect(() => stagedRepo({ linux: STAGED.replace("sandbox/get]", "sandbox/]") })).not.toThrow()
    expect(() => stagedRepo({ linux: STAGED.replace("sandbox/get]", "sandbox/tools/]") })).toThrow("usr/local/lib/sandbox/tools/, which is not")
  } finally {
    cleanRepos()
  }
})

it("loads the linux base: Ubuntu by its digest, privileged with a volume for Docker's data, VS Code in node 1", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const p = l.profile
  expect(p.base).toBe("ubuntu:26.04@sha256:f144425ff09be612d6d9ad965196e9cdc23dae1f42110a8a11a3e9a8198759f7")
  expect(p.entrypoint).toEqual(["/usr/local/bin/sandbox-dockerd", "supervise"])
  expect(p.privileged).toBe(true)
  expect(p.shell).toEqual(["bash", "-l"])
  expect(p.workdir).toBe("/root/lab")
  expect(p.volumes).toEqual(["/var/lib/docker"])
  expect(p.mirror).toBe(true)
  expect(p.editor).toEqual({ port: 8090 })
  expect(p.nodes).toEqual({ default: 1, max: 3 })
  expect(p.resources).toEqual({ memory: 2048, cpus: 2 })
  expect(p.ports).toEqual(Array.from({ length: 10 }, (_, i) => 8080 + i))
  expect(p.ready.run).toStartWith("sandbox-ready && ")
  expect(p.reset).toBe("sandbox-reset")
  expect(p.stop).toBeUndefined()
})

it("builds the linux base without Docker, which its add-on installs, and says so when a Docker command runs", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  expect(prepareScript(l.profile)).not.toMatch(/docker-ce|download\.docker\.com|docker\.docker/)
  expect(prepareScript(l.profile)).toMatch(/ zstd /)
  expect(l.files.map((f) => f.name).filter((n) => n.startsWith("etc/docker/"))).toEqual([])
  // a PATH with no dockerd on it, as in a node before the add-on is on; nothing else runs before the check
  const script = path.join(l.dir, l.profile.files ?? "", "usr/local/bin/sandbox-dockerd")
  for (const cmd of ["restart", "stop", "start", "reload", "status", "config-reset", "logs"]) {
    const r = Bun.spawnSync(["/bin/sh", script, cmd], { env: { PATH: "/nonexistent" }, stdout: "pipe", stderr: "pipe" })
    expect(`${cmd} ${r.exitCode} ${r.stderr.toString().trim()}`).toBe(`${cmd} 1 Docker is not installed. Turn on the Docker add-on on the sandbox page.`)
  }
})

it("ships the linux base's commands executable, and its settings as JSON", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const file = (name: string) => l.files.find((f) => f.name === name)
  for (const name of [
    "usr/local/bin/sandbox-dockerd",
    "usr/local/bin/sandbox-editor",
    "usr/local/bin/sandbox-ready",
    "usr/local/bin/sandbox-reset",
    "usr/local/lib/sandbox/get",
    "usr/local/lib/sandbox/packages",
    "usr/local/lib/sandbox/stash",
    "usr/local/lib/sandbox/vsix",
  ])
    expect(`${name} ${file(name)?.mode.toString(8)}`).toBe(`${name} 755`)
  for (const name of ["usr/local/lib/sandbox/sandbox-editor.cjs", "etc/profile.d/switchyard.sh", "etc/switchyard/motd", "root/.bashrc"])
    expect(`${name} ${file(name)?.mode.toString(8)}`).toBe(`${name} 644`)
  const json = (name: string) => JSON.parse(new TextDecoder().decode(file(name)?.content ?? new Uint8Array()))
  const settings = json("usr/local/share/sandbox/vscode/linux.json")
  expect(settings).toMatchObject({
    "workbench.startupEditor": "none",
    "terminal.integrated.defaultProfile.linux": "bash",
    "remote.autoForwardPorts": false,
  })
  // every save formats the file: VS Code formats a save it makes as the editor loses focus, to
  // the terminal, another file or the page around it, and never one it makes after a delay
  expect(settings).toMatchObject({ "editor.formatOnSave": true, "files.autoSave": "onFocusChange" })
  // the add-ons pin their extensions, and VS Code would otherwise swap in the marketplace's latest
  expect(settings).toMatchObject({ "extensions.autoUpdate": false, "extensions.autoCheckUpdates": false })
  // Docker's settings are its add-on's, and VS Code's machine settings are what sandbox-editor merges
  expect(Object.keys(settings)).not.toContain("docker.lsp.telemetry")
  // the font VS Code draws code in on each system, the Mac's Menlo first, then Windows' and Linux's,
  // and JetBrains Mono with its ligatures where the browser has none of them, which the editor's
  // gate serves from Ubuntu's package; the terminal's is the editor's. VS Code's own weight and
  // line height, at the size it gives Linux: in a browser on a Mac it would take the Mac's 12
  expect(settings).toMatchObject({
    "editor.fontFamily": "Menlo, Monaco, Consolas, 'Droid Sans Mono', 'JetBrains Mono', 'Courier New', monospace",
    "editor.fontLigatures": true,
    "editor.fontSize": 14,
    "terminal.integrated.fontSize": 14,
  })
  for (const k of ["editor.fontWeight", "editor.lineHeight", "terminal.integrated.fontFamily", "terminal.integrated.lineHeight"])
    expect(Object.keys(settings)).not.toContain(k)
  expect(prepareScript(l.profile)).toMatch(/ fonts-jetbrains-mono$/m)
  // one theme, Cursor's dark one, pinned, whatever the browser asks for; its package carries
  // node_modules its themes never load
  expect(settings["workbench.colorTheme"]).toBe("Cursor Dark")
  for (const k of ["window.autoDetectColorScheme", "workbench.preferredDarkColorTheme", "workbench.preferredLightColorTheme"])
    expect(Object.keys(settings)).not.toContain(k)
  expect(prepareScript(l.profile)).toContain("vsix https://open-vsx.org/api/LhacenMed/cursor-noir/1.0.1/file/LhacenMed.cursor-noir-1.0.1.vsix")
  expect(prepareScript(l.profile)).toContain("rm -rf /opt/vscode-extensions/lhacenmed.cursor-noir-1.0.1/node_modules")
  expect(prepareScript(l.profile)).not.toContain("tokyo-night")
  expect(file("root/.openvscode-server/data/Machine/settings.json")).toBeUndefined()
})

it("writes the linux base's scripts and its prepare as plain sh, which is dash in the image", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const scripts = l.files.filter((f) => f.mode === 0o755 || f.name.endsWith(".sh") || f.name === "root/.bashrc").map((f) => f.name)
  expect(scripts).toEqual([
    "etc/profile.d/switchyard.sh",
    "root/.bashrc",
    "usr/local/bin/sandbox-dockerd",
    "usr/local/bin/sandbox-editor",
    "usr/local/bin/sandbox-ready",
    "usr/local/bin/sandbox-reset",
    "usr/local/lib/sandbox/get",
    "usr/local/lib/sandbox/packages",
    "usr/local/lib/sandbox/stash",
    "usr/local/lib/sandbox/vsix",
  ])
  for (const name of scripts) expect(`${name}: ${syntax([path.join(l.dir, l.profile.files ?? "", name)])}`).toBe(`${name}: 0`)
  for (const s of stagesOf(l)) expect(`${s.name}: ${syntax(["-c", `set -e\n${s.script}`])}`).toBe(`${s.name}: 0`)
})

it("gives the linux base the Docker add-on: the pinned engine and extension, held, and its two files", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const d = l.addons.find((a) => a.addon.name === "docker")
  if (!d) throw new Error("the docker add-on is missing")
  expect(d.profile).toBe("linux")
  expect(d.hash).toMatch(/^[0-9a-f]{12}$/)
  expect(d.addon.title).toBe("Docker")
  expect(d.addon.ready).toEqual({ run: "docker version --format '{{.Server.Version}}'", timeout: 90 })
  expect(d.addon.memory).toBeUndefined()
  expect(d.addon.install).toContain("docker-ce=5:29.8.1-$v docker-ce-cli=5:29.8.1-$v containerd.io=2.3.5-$v")
  expect(d.addon.install).toContain("docker-buildx-plugin=0.37.1-$v docker-compose-plugin=5.5.1-$v")
  expect(d.addon.install).toContain("apt-mark hold docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin")
  expect(d.addon.install).toContain("/0.18.0/file/docker.docker-0.18.0@linux-$a.vsix")
  expect(d.addon.remove).toContain("packages remove docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin")
  expect(d.addon.remove).toContain("vsix remove docker.docker")
  expect(d.addon.reset).toContain("docker image prune -f")
  expect(d.files.map((f) => `${f.name} ${f.mode.toString(8)}`)).toEqual([
    "etc/docker/daemon.default.json 644",
    "usr/local/share/sandbox/vscode/docker.json 644",
  ])
  const json = (name: string) => JSON.parse(new TextDecoder().decode(d.files.find((f) => f.name === name)?.content ?? new Uint8Array()))
  expect(json("etc/docker/daemon.default.json")).toEqual({ hosts: ["unix:///var/run/docker.sock"], "registry-mirrors": ["http://mirror:5000"] })
  expect(json("usr/local/share/sandbox/vscode/docker.json")).toEqual({ "docker.lsp.telemetry": "off" })
})

it("writes every add-on's scripts as plain sh and its settings as JSON, and the clean test skips the folders that change on their own", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  expect(l.addons.map((a) => a.addon.name)).toEqual(["docker", "rust"])
  for (const la of l.addons) {
    const a = la.addon
    const scripts = { install: a.install, remove: a.remove, reset: a.reset ?? "", ready: a.ready.run }
    for (const [what, script] of Object.entries(scripts)) expect(`${a.name} ${what}: ${syntax(["-c", `set -e\n${script}`])}`).toBe(`${a.name} ${what}: 0`)
    for (const f of la.files.filter((f) => f.mode === 0o755 || f.name.endsWith(".sh")))
      expect(`${f.name}: ${syntax([path.join(la.dir, a.files ?? "", f.name)])}`).toBe(`${f.name}: 0`)
    for (const f of la.files.filter((f) => f.name.endsWith(".json"))) expect(() => JSON.parse(new TextDecoder().decode(f.content))).not.toThrow()
  }
  const manifest = path.join(l.dir, "manifest.sh")
  expect(syntax([manifest])).toBe("0")
  const text = fs.existsSync(manifest) ? fs.readFileSync(manifest, "utf8") : ""
  expect([...text.matchAll(/-path (\S+)/g)].map((m) => m[1])).toEqual([
    "/proc",
    "/sys",
    "/dev",
    "/run",
    "/tmp",
    "/var/log",
    "/var/cache",
    "/var/lib/apt/lists",
    "/root/.openvscode-server",
    "/root/lab",
    "/var/lib/docker",
  ])
  expect(text).toContain("-name *-old -o -regex /etc/[^/]*-")
})

it("leaves the machine as it was when Docker comes off: no stale priorities for a hold to copy, VS Code's list in one form, containerd's folders gone", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  // the Ubuntu image's own list of available packages, which `apt-mark hold` copies priorities from
  // into dpkg's status: cleared after the base's last install, so nothing fills it again
  const prepare = prepareScript(l.profile)
  expect(prepare.lastIndexOf("\ndpkg --clear-avail\n")).toBeGreaterThan(prepare.lastIndexOf("apt-get install"))
  // VS Code writes each location with or without the paths it worked out, as it happens to
  const vsix = new TextDecoder().decode(l.files.find((f) => f.name === "usr/local/lib/sandbox/vsix")?.content ?? new Uint8Array())
  expect(vsix).toContain(`jq -cj 'map(.location |= del(.fsPath, .external) | .identifier |= del(.uuid))'`)
  expect(l.addons.find((a) => a.addon.name === "docker")?.addon.remove).toContain(" /opt/containerd ")
})

it("gives the linux base the Rust add-on in place of the rust profile: the pinned toolchains and tools, a stash, the graders and VS Code's Rust settings", () => {
  const m = loadProfiles(findRoot(import.meta.dir))
  expect(m.has("rust")).toBe(false)
  const r = get(m, "linux").addons.find((a) => a.addon.name === "rust")
  if (!r) throw new Error("the rust add-on is missing")
  expect(r.addon.title).toBe("Rust")
  expect(r.addon.memory).toBe(2560)
  expect(r.addon.ready).toEqual({ run: "rustc --version | cut -d' ' -f2", timeout: 120 })
  expect(r.addon.install).toContain("rustup/archive/1.29.1/")
  expect(r.addon.install).toContain("--default-toolchain 1.99.0")
  expect(r.addon.install).toContain("toolchain install --no-self-update nightly-2026-10-11")
  expect(r.addon.install).toContain("if stash restore $keep; then")
  expect(r.addon.install).toContain("stash save $keep")
  expect(r.addon.install).not.toMatch(/nvim|neovim/i)
  expect(r.addon.remove).toContain("rm -rf /root/.rustup /root/.cargo /root/.cache/miri")
  expect(r.addon.reset).toContain("rustup override unset --path")
  expect(r.files.map((f) => `${f.name} ${f.mode.toString(8)}`)).toEqual([
    "etc/profile.d/rust.sh 644",
    "opt/sy-crates/Cargo.lock 644",
    "opt/sy-crates/Cargo.toml 644",
    "opt/sy-crates/src/lib.rs 644",
    "root/.gdbinit 644",
    "root/.lldbinit 644",
    "usr/local/bin/sy-build 755",
    "usr/local/bin/sy-lint 755",
    "usr/local/bin/sy-run 755",
    "usr/local/bin/sy-test 755",
    "usr/local/lib/sandbox/rust-projects/extension/extension.js 644",
    "usr/local/lib/sandbox/rust-projects/extension/package.json 644",
    "usr/local/lib/sandbox/rust-projects/extension/projects.js 644",
    "usr/local/share/sandbox/vscode/rust.json 644",
  ])
  // its own VS Code extension, packed in the node and installed as the pinned ones are, which keeps
  // rust-analyzer to every project and lone .rs file in the open folders
  const manifest = r.files.find((f) => f.name === "usr/local/lib/sandbox/rust-projects/extension/package.json")
  expect(JSON.parse(new TextDecoder().decode(manifest?.content ?? new Uint8Array()))).toMatchObject({
    publisher: "switchyard",
    name: "rust-projects",
    main: "./extension.js",
    extensionKind: ["workspace"],
  })
  expect(r.addon.install).toContain('(cd /usr/local/lib/sandbox/rust-projects && zip -qr "$e/rust-projects.vsix" extension)')
  expect(r.addon.install).toContain('vsix "$e/rust-projects.vsix"')
  expect(r.addon.remove).toContain("vsix remove switchyard.rust-projects")
  const vsix = new TextDecoder().decode(get(m, "linux").files.find((f) => f.name === "usr/local/lib/sandbox/vsix")?.content ?? new Uint8Array())
  expect(vsix).toContain('if [ -f "$1" ]; then f=$1; else f=$(/usr/local/lib/sandbox/get "$@"); fi')
  const settings = r.files.find((f) => f.name === "usr/local/share/sandbox/vscode/rust.json")
  expect(JSON.parse(new TextDecoder().decode(settings?.content ?? new Uint8Array()))).toEqual({
    "rust-analyzer.server.path": "/root/.cargo/bin/rust-analyzer",
    "rust-analyzer.check.command": "clippy",
    "[rust]": { "editor.defaultFormatter": "rust-lang.rust-analyzer" },
    "[toml]": { "editor.defaultFormatter": "tamasfe.even-better-toml" },
  })
})

it("keeps the base's GNU coreutils when Rust comes on: a C toolchain without build-essential, which in 26.04 pulls in the Rust ones", () => {
  const r = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons.find((a) => a.addon.name === "rust")
  if (!r) throw new Error("the rust add-on is missing")
  for (const script of [r.addon.install, r.addon.remove]) {
    expect(script).not.toMatch(/^\s*(packages install|set --) .*\bbuild-essential\b/m)
    expect(script).toContain("gcc g++ make libc6-dev pkg-config libssl-dev gdb lldb valgrind musl-tools ripgrep")
  }
})

it("takes off what only an add-on pulled in, by the archive's priorities: its remove fetches the package lists, as its install does", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const packages = new TextDecoder().decode(l.files.find((f) => f.name === "usr/local/lib/sandbox/packages")?.content ?? new Uint8Array())
  // dpkg keeps the priority each package's own control file gave it, which can say required where
  // the archive says important, and apt never autoremoves a required package
  const remove = packages.slice(packages.indexOf("\n  remove)"))
  expect(remove).toMatch(/\n    fetch\b/)
  expect(remove.indexOf("\n    fetch")).toBeLessThan(remove.indexOf("apt-get autoremove"))
  expect(remove.indexOf("apt-get autoremove")).toBeLessThan(remove.indexOf("\n    drop\n"))
})
