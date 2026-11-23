import { expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { findProfileRoot, findRoot } from "@switchyard/kit/fs"
import type { PrepareStage, Profile } from "@switchyard/kit/profile"
import { type LoadedProfile, loadProfiles, profileHash } from "../profiles"
import { stagesOf } from "../stages"
import { addonRepo, cleanRepos, LINUX, linuxOf, STAGED, stagedRepo } from "./addon-repo"

/** the profile's prepare as one script: its stages' scripts, in order */
const prepareScript = (p: Profile) => (typeof p.prepare === "string" ? p.prepare : p.prepare.map((s) => s.run).join("\n"))

/** `sh -n`: the exit status and what it said, or "0" for a script that parses */
const syntax = (args: string[]) => {
  const r = Bun.spawnSync(["sh", "-n", ...args], { stdout: "pipe", stderr: "pipe" })
  return `${r.exitCode} ${r.stderr.toString().trim()}`.trim()
}

it("loads the one machine there is, Linux", () => {
  expect([...loadProfiles(findRoot(import.meta.dir)).keys()]).toEqual(["linux"])
})

it("hashes the recipe and the files", () => {
  const d = loadProfiles(findRoot(import.meta.dir)).get("linux")
  if (!d) throw new Error("the linux profile is missing")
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

it("leaves out Syncthing's conflict copies, which would put a stale file in the image and change its hash", () => {
  try {
    const sh = { "etc/profile.d/switchyard.sh": "new" }
    const linux = `${LINUX}files: files/\n`
    const clean = linuxOf(addonRepo({ linux, files: sh }))
    // Syncthing keeps the extension, so /etc/profile would source this copy at every login
    const copy = linuxOf(addonRepo({ linux, files: { ...sh, "etc/profile.d/switchyard.sync-conflict-20261101-151956-LIWAKSI.sh": "old" } }))
    expect(copy.files.map((f) => f.name)).toEqual(["etc/profile.d/switchyard.sh"])
    expect(copy.hash).toBe(clean.hash)
  } finally {
    cleanRepos()
  }
})

it("hashes the volumes a profile keeps, and leaves a profile without any as it was", () => {
  try {
    const d = linuxOf(addonRepo({ linux: LINUX.replace("volumes: [/var/lib/docker]\n", "") }))
    expect(d.profile.volumes).toEqual([])
    expect(profileHash({ ...d.profile, volumes: ["/var/lib/docker"] }, d.files)).not.toBe(d.hash)
    expect(profileHash({ ...d.profile, volumes: [] }, d.files)).toBe(d.hash)
  } finally {
    cleanRepos()
  }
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

it("loads the linux base: Ubuntu by its digest, privileged with volumes for Docker's data and the learner's, VS Code in node 1", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const p = l.profile
  expect(p.base).toBe("ubuntu:26.04@sha256:f144425ff09be612d6d9ad965196e9cdc23dae1f42110a8a11a3e9a8198759f7")
  expect(p.entrypoint).toEqual(["/usr/local/bin/sandbox-dockerd", "supervise"])
  expect(p.privileged).toBe(true)
  expect(p.shell).toEqual(["zsh", "-l"])
  expect(p.user).toBe("learner")
  expect(p.workdir).toBe("/home/learner/lab")
  expect(p.volumes).toEqual(["/var/lib/docker", "/home/learner/.local/share"])
  expect(p.mirror).toBe(true)
  expect(p.editor).toEqual({ port: 8090 })
  expect(p.nodes).toEqual({ default: 1, max: 3 })
  expect(p.resources).toEqual({ memory: 2048, cpus: 2 })
  // 3000, 4173 and 5173 are where a web project's dev and preview servers listen, published so a
  // page served in the sandbox opens in a tab; 9090 is where the Docker course's lessons publish
  // Prometheus and the like
  expect(p.ports).toEqual([3000, 4173, 5173, ...Array.from({ length: 10 }, (_, i) => 8080 + i), 9090])
  expect(p.ready.run).toStartWith("sandbox-ready && ")
  expect(p.reset).toBe("sandbox-reset")
  // the NFS containers go before the node, and a node without Docker skips it
  expect(p.stop).toStartWith("command -v docker >/dev/null || exit 0\n")
})

it("installs the linux base's packages from Ubuntu's snapshot of one moment, so every build, add-on and apt-get in a node gets the same versions", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const system = (l.profile.prepare as PrepareStage[]).find((s) => s.name === "system")?.run ?? ""
  // the CA certificates the https snapshot needs come first, from the release, which never changes
  const boot = system.indexOf("src http://archive.ubuntu.com/ubuntu resolute\n")
  const snap = system.indexOf('src "https://snapshot.ubuntu.com/ubuntu/$snapshot" "resolute resolute-updates resolute-backports resolute-security"\n')
  expect(system).toContain("snapshot=20261012T220000Z\n")
  expect(boot).toBeGreaterThan(-1)
  expect(system.indexOf("apt-get install -y -q --no-install-recommends ca-certificates\n")).toBeGreaterThan(boot)
  expect(snap).toBeGreaterThan(system.indexOf("apt-get install -y -q --no-install-recommends ca-certificates\n"))
  // every other install comes after the switch, and the sources stay in the image for the nodes
  expect(system.indexOf("coreutils-from-gnu")).toBeGreaterThan(snap)
  expect(system).not.toContain("ubuntu.sources.bak")
  expect(system).not.toMatch(/ports\.ubuntu\.com/)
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

it("ships every script with a #! line executable, as the entrypoint, sandbox-reset and the add-ons run them by path", () => {
  // git keeps the mode, and the image gets the one git has: a script committed without its x bit
  // fails with "Permission denied" (exit 126) on every machine whose checkout does not hand it one
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const sets = [{ who: "linux", files: l.files }, ...l.addons.map((a) => ({ who: a.addon.name, files: a.files }))]
  const notRunnable: string[] = []
  for (const { who, files } of sets)
    for (const f of files)
      if (new TextDecoder().decode(f.content.subarray(0, 2)) === "#!" && f.mode !== 0o755) notRunnable.push(`${who}: ${f.name} ${f.mode.toString(8)}`)
  expect(notRunnable).toEqual([])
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
    "usr/local/lib/sandbox/minimized",
    "usr/local/lib/sandbox/packages",
    "usr/local/lib/sandbox/stash",
    "usr/local/lib/sandbox/vsix",
  ])
    expect(`${name} ${file(name)?.mode.toString(8)}`).toBe(`${name} 755`)
  for (const name of [
    "usr/local/lib/sandbox/sandbox-editor.cjs",
    "etc/profile.d/switchyard.sh",
    "etc/switchyard/motd",
    "root/.bashrc",
    "root/.zprofile",
    "root/.zshrc",
    "home/learner/.zshenv",
    "home/learner/.zprofile",
    "home/learner/.zshrc",
    "home/learner/.oh-my-zsh/custom/themes/switchyard.zsh-theme",
  ])
    expect(`${name} ${file(name)?.mode.toString(8)}`).toBe(`${name} 644`)
  // the learner's terminal opens on one line, the system's name, as a login on Ubuntu starts with it
  expect(new TextDecoder().decode(file("etc/switchyard/motd")?.content)).toBe("Ubuntu 26.04 LTS\n")
  const json = (name: string) => JSON.parse(new TextDecoder().decode(file(name)?.content ?? new Uint8Array()))
  const settings = json("usr/local/share/sandbox/vscode/linux.json")
  expect(settings).toMatchObject({
    "workbench.startupEditor": "none",
    "terminal.integrated.defaultProfile.linux": "zsh",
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
  // gate serves from Ubuntu's package; the terminal's is the editor's. Bold, and at 16 px, the
  // weight and size the owner reads code at: VS Code gives Linux 14 at a normal weight, and a
  // browser on a Mac the Mac's 12. VS Code's own line height
  expect(settings).toMatchObject({
    "editor.fontFamily": "Menlo, Monaco, Consolas, 'Droid Sans Mono', 'JetBrains Mono', 'Courier New', monospace",
    "editor.fontLigatures": true,
    "editor.fontSize": 16,
    "editor.fontWeight": "bold",
    "terminal.integrated.fontSize": 16,
  })
  for (const k of ["editor.lineHeight", "terminal.integrated.fontFamily", "terminal.integrated.lineHeight"]) expect(Object.keys(settings)).not.toContain(k)
  expect(prepareScript(l.profile)).toMatch(/ fonts-jetbrains-mono$/m)
  // tsserver defaults to a 3 GB heap, which is more than a node's whole memory budget, so V8 grows
  // past what the machine has and the kernel kills it: VS Code reports that as "Channel closed".
  // A cap under the budget makes it collect instead. Type acquisition fetches @types the sandbox's
  // own install already has, over a network the node may not have, in a process per window
  expect(settings).toMatchObject({
    "typescript.tsserver.maxTsServerMemory": 1024,
    "typescript.disableAutomaticTypeAcquisition": true,
  })
  expect(settings["typescript.tsserver.maxTsServerMemory"]).toBeLessThan(l.profile.resources.memory)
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
    "usr/local/lib/sandbox/minimized",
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
  expect(d.addon.install).toContain("docker-buildx-plugin=0.37.1-$v docker-compose-plugin=5.5.1-$v util-linux-extra")
  expect(d.addon.install).toContain("apt-mark hold docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin")
  expect(d.addon.install).toContain("/0.18.0/file/docker.docker-0.18.0@linux-$a.vsix")
  // pivot_root, for the lessons that build a container by hand: Ubuntu ships it apart from util-linux
  expect(d.addon.remove).toContain("packages remove docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin util-linux-extra")
  expect(d.addon.remove).toContain("vsix remove docker.docker")
  // the learner's client settings go with root's, and the group docker stays: it is the base's
  expect(d.addon.remove).toContain(" /root/.docker /home/learner/.docker")
  expect(d.addon.remove).not.toContain("groupdel")
  expect(d.addon.reset).toContain("docker image prune -f")
  expect(d.files.map((f) => `${f.name} ${f.mode.toString(8)}`)).toEqual([
    "etc/docker/daemon.default.json 644",
    "usr/local/share/sandbox/vscode/docker.json 644",
  ])
  const json = (name: string) => JSON.parse(new TextDecoder().decode(d.files.find((f) => f.name === name)?.content ?? new Uint8Array()))
  expect(json("etc/docker/daemon.default.json")).toEqual({ hosts: ["unix:///var/run/docker.sock"], "registry-mirrors": ["http://mirror:5000"] })
  expect(json("usr/local/share/sandbox/vscode/docker.json")).toEqual({ "docker.lsp.telemetry": "off" })
})

it("gives the C add-on clangd's VS Code extension, pinned and removed with it, and settings that parse a lone .c file as the course's C23", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const c = l.addons.find((a) => a.addon.name === "c")
  if (!c) throw new Error("the c add-on is missing")
  expect(c.addon.install).toContain("/vscode-clangd/0.6.0/file/llvm-vs-code-extensions.vscode-clangd-0.6.0.vsix")
  expect(c.addon.install).toContain("32030694fa6c0ef438f4e4219f84677cd32f603c7faa4c71a283efc1f5b51751")
  expect(c.addon.remove).toContain("vsix remove llvm-vs-code-extensions.vscode-clangd")
  const f = c.files.find((x) => x.name === "usr/local/share/sandbox/vscode/c.json")
  if (!f) throw new Error("the c add-on has no editor settings")
  expect(f.mode.toString(8)).toBe("644")
  expect(JSON.parse(new TextDecoder().decode(f.content))).toEqual({
    "clangd.fallbackFlags": ["-std=c23", "-Wall", "-Wextra"],
    "[c]": { "editor.defaultFormatter": "llvm-vs-code-extensions.vscode-clangd" },
  })
})

it("ships every add-on's programs executable", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const programs = l.addons.flatMap((la) =>
    la.files.filter((f) => f.name.startsWith("usr/local/bin/")).map((f) => `${la.addon.name} ${f.name} ${f.mode.toString(8)}`),
  )
  expect(programs).toContain("linux-lab usr/local/bin/lab 755")
  for (const p of programs) expect(p).toEndWith(" 755")
})

it("boots the lab machine under umask 022, whatever umask the learner's shell has", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const lab = l.addons.find((la) => la.addon.name === "linux-lab")?.files.find((f) => f.name === "usr/local/bin/lab")
  const lines = new TextDecoder().decode(lab?.content).split("\n")
  // after umask 077 the machine's / would come out 700, and no service but root's could start in it
  const umask = lines.indexOf("umask 022")
  expect(umask).toBeGreaterThan(-1)
  expect(umask).toBeLessThan(lines.findIndex((s) => /\bmkdir\b/.test(s)))
})

it("boots the lab machine with CAP_SYSLOG, so its root reads the kernel's ring buffer as an installed Ubuntu's does", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const lab = l.addons.find((la) => la.addon.name === "linux-lab")?.files.find((f) => f.name === "usr/local/bin/lab")
  const text = new TextDecoder().decode(lab?.content).split("\\\n").join("")
  // nspawn's default set leaves it out: sudo dmesg in the learner's shell said Operation not permitted,
  // while lab run, which nsenter starts with the node's set, read it
  const nspawn = text.split("\n").find((s) => /exec systemd-nspawn /.test(s)) ?? ""
  expect(nspawn).toMatch(/\s--capability=CAP_SYSLOG\b/)
})

it("boots the lab machine with none of the node's crontabs, at jobs or anacron timestamps", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const lab = l.addons.find((la) => la.addon.name === "linux-lab")?.files.find((f) => f.name === "usr/local/bin/lab")
  const text = new TextDecoder().decode(lab?.content)
  const start = text.indexOf("\nprepare() {")
  const prepare = text.slice(start, text.indexOf("\n}\n", start))
  // the machine's / is an overlay on the node's: a crontab made in the node by mistake was in every boot
  const clear =
    prepare
      .split("\\\n")
      .join("")
      .split("\n")
      .find((s) => /^\s*find .* -delete\b/.test(s)) ?? ""
  for (const d of ["cron/crontabs", "cron/atjobs", "cron/atspool", "anacron"]) expect(clear).toContain(` $r/var/spool/${d} `)
  expect(clear).toContain("-mindepth 1")
  expect(prepare).toMatch(/echo 0 >\$r\/var\/spool\/cron\/atjobs\/\.SEQ/)
})

it("prepares the lab machine's upper layer once, so a reboot from inside the machine keeps the units it enabled and the crontabs it made, as a disk does", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const lab = l.addons.find((la) => la.addon.name === "linux-lab")?.files.find((f) => f.name === "usr/local/bin/lab")
  const text = new TextDecoder().decode(lab?.content)
  const from = text.indexOf("\nstart() {")
  const start = text.slice(from, text.indexOf("\n}\n", from))
  // the upper layer is on $R's tmpfs, which only lab stop unmounts: systemctl reboot in the machine
  // ends nspawn and leaves it, and a second prepare took every unit the learner had enabled
  expect(start).toContain("[ -e $R/prepared ] || { prepare && : >$R/prepared; }")
  expect(start.split("\n").some((s) => /^\s*prepare\s*$/.test(s))).toBe(false)
})

it("waits for a machine rebooting from inside to end before logging in, as its shell ends a moment before nspawn does", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const lab = l.addons.find((la) => la.addon.name === "linux-lab")?.files.find((f) => f.name === "usr/local/bin/lab")
  const text = new TextDecoder().decode(lab?.content)
  const from = text.indexOf("\nstart() {")
  const start = text.slice(from, text.indexOf("\n}\n", from))
  // stopping, then a bus that refuses, then no nspawn: a lab typed in between logged in to the old boot
  const ask = start.indexOf('timeout 5 nsenter --all --target "$L" systemctl is-system-running 2>/dev/null')
  expect(ask).toBeGreaterThan(-1)
  const wait = start.indexOf("stopping | '')", ask)
  expect(wait).toBeGreaterThan(ask)
  expect(start.indexOf("while nspawn_pid >/dev/null && [ $i -lt 300 ]; do", wait)).toBeGreaterThan(wait)
  // before the machine still there is taken as booted
  expect(ask).toBeLessThan(start.indexOf("if L=$(leader); then\n    routes\n    return 0"))
})

it("says nothing of a boot that failed, when lab stop finds the PID it left behind", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const lab = l.addons.find((la) => la.addon.name === "linux-lab")?.files.find((f) => f.name === "usr/local/bin/lab")
  const text = new TextDecoder().decode(lab?.content)
  const start = text.indexOf("\nbooting() {")
  const booting = text.slice(start, text.indexOf("\n}\n", start) + 3)
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "sy-lab-"))
  try {
    // only a boot that gets the machine running removes /run/lab.boot, and its process is gone by
    // the next stop: dash said "cannot open /proc/PID/cmdline" in a task's setup
    fs.writeFileSync(path.join(dir, "lab.boot"), "999999999\n")
    const fn = booting.replaceAll("/run/lab.boot", path.join(dir, "lab.boot")).replaceAll("/proc/", `${dir}/proc/`)
    const r = Bun.spawnSync(["sh", "-c", `${fn}\nbooting; echo "status $?"`], { stdout: "pipe", stderr: "pipe" })
    expect(r.stdout.toString()).toBe("status 1\n")
    expect(r.stderr.toString()).toBe("")
  } finally {
    fs.rmSync(dir, { recursive: true, force: true })
  }
})

it("starts udevd in the lab machine when udev is installed, though its /sys is read-only, and leaves the triggers off", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const lab = l.addons.find((la) => la.addon.name === "linux-lab")?.files.find((f) => f.name === "usr/local/bin/lab")
  const text = new TextDecoder().decode(lab?.content)
  const start = text.indexOf("\nudevd() {")
  expect(start).toBeGreaterThan(-1)
  const fn = text.slice(start, text.indexOf("\n}\n", start) + 3)
  const prepare = text.slice(text.indexOf("\nprepare() {"), text.indexOf("\n}\n", text.indexOf("\nprepare() {")))
  expect(prepare).toMatch(/^\s*udevd$/m)
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "sy-lab-"))
  const units = path.join(dir, "usr/lib/systemd/system")
  const run = () => {
    const r = Bun.spawnSync(["sh", "-c", `${fn}\nr=${dir}; udevd; echo "status $?"`], { stdout: "pipe", stderr: "pipe" })
    expect(r.stderr.toString()).toBe("")
    return r.stdout.toString()
  }
  const dropins = () =>
    fs.existsSync(units)
      ? fs
          .readdirSync(units, { recursive: true })
          .map(String)
          .filter((f) => f.endsWith(".conf"))
          .sort()
      : []
  try {
    // without udev, as in every module before linux-net brings it, the machine is as it was
    expect(run()).toBe("status 0\n")
    expect(dropins()).toEqual([])
    // netplan apply and try reload udevd, and stopped with udevadm's "No such file or directory"
    // while its units' ConditionPathIsReadWrite=/sys kept it off
    fs.mkdirSync(units, { recursive: true })
    for (const u of ["systemd-udevd.service", "systemd-udevd-control.socket", "systemd-udevd-kernel.socket", "systemd-udev-trigger.service"])
      fs.writeFileSync(path.join(units, u), "[Unit]\nConditionPathIsReadWrite=/sys\n")
    expect(run()).toBe("status 0\n")
    expect(dropins()).toEqual(["systemd-udevd-control.socket.d/lab.conf", "systemd-udevd-kernel.socket.d/lab.conf", "systemd-udevd.service.d/lab.conf"])
    for (const d of dropins()) expect(fs.readFileSync(path.join(units, d), "utf8")).toBe("[Unit]\nConditionPathIsReadWrite=\n")
  } finally {
    fs.rmSync(dir, { recursive: true, force: true })
  }
})

it("names the lab machine in files of mode 644, not the 755 of the image's empty placeholders", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const lab = l.addons.find((la) => la.addon.name === "linux-lab")?.files.find((f) => f.name === "usr/local/bin/lab")
  const text = new TextDecoder().decode(lab?.content)
  const start = text.indexOf("\nnames() {")
  expect(start).toBeGreaterThan(-1)
  const fn = text.slice(start, text.indexOf("\n}\n", start) + 3)
  const prepare = text.slice(text.indexOf("\nprepare() {"), text.indexOf("\n}\n", text.indexOf("\nprepare() {")))
  expect(prepare).toMatch(/^\s*names$/m)
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "sy-lab-"))
  const etc = path.join(dir, "etc")
  const mode = (f: string) => fs.statSync(path.join(etc, f)).mode & 0o777
  try {
    // Docker's placeholders in the image: a redirect into them kept their mode
    fs.mkdirSync(etc)
    for (const f of ["hostname", "hosts", "resolv.conf"]) {
      fs.writeFileSync(path.join(etc, f), "")
      fs.chmodSync(path.join(etc, f), 0o755)
    }
    const r = Bun.spawnSync(["sh", "-c", `${fn}\nr=${dir}; M=lab2; names; echo "status $?"`], { stdout: "pipe", stderr: "pipe" })
    expect(r.stderr.toString()).toBe("")
    expect(r.stdout.toString()).toBe("status 0\n")
    expect(["hostname", "hosts", "resolv.conf"].map(mode)).toEqual([0o644, 0o644, 0o644])
    expect(fs.readFileSync(path.join(etc, "hostname"), "utf8")).toBe("lab2\n")
    expect(fs.readFileSync(path.join(etc, "hosts"), "utf8")).toBe(
      "127.0.0.1 localhost\n::1 localhost ip6-localhost ip6-loopback\n10.200.1.2 lab1\n10.200.2.2 lab2\n10.200.3.2 lab3\n",
    )
    expect(fs.readFileSync(path.join(etc, "resolv.conf"), "utf8")).toBe("")
  } finally {
    fs.rmSync(dir, { recursive: true, force: true })
  }
})

it("boots the lab machine with a stock Ubuntu's apt settings, and with linux-system on gives its apt the archive in /srv/ubuntu", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const lab = l.addons.find((la) => la.addon.name === "linux-lab")?.files.find((f) => f.name === "usr/local/bin/lab")
  const text = new TextDecoder().decode(lab?.content)
  const start = text.indexOf("\nprepare() {")
  const prepare = text.slice(start, text.indexOf("\n}\n", start))
  // the image's are a container's: downloads deleted, no translations, gzipped lists, no daily updates
  expect(prepare).toContain("rm -f $r/etc/apt/apt.conf.d/docker-*")
  // the machine has no network: the snapshot's sources give way to the add-on's copy, when it is there
  const local = prepare.slice(prepare.indexOf("if [ -d $r/srv/ubuntu/dists ]; then"))
  expect(local).not.toBe(prepare)
  expect(local).toContain("rm -f $r/etc/apt/sources.list.d/*")
  expect(local).toContain(">$r/etc/apt/sources.list.d/ubuntu.sources")
  for (const field of [
    "Types: deb",
    "URIs: file:/srv/ubuntu",
    "Suites: resolute resolute-updates",
    "Suites: resolute-security",
    "Components: main universe",
    "Signed-By: /usr/share/keyrings/switchyard-archive-keyring.gpg",
  ])
    expect(local).toContain(`'${field}'`)
})

it("takes the immutable and append-only flags off ~/lab and /tmp, so the base's reset can empty them", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const reset = l.addons.find((la) => la.addon.name === "linux-lab")?.addon.reset ?? ""
  // a file left with chattr +i or +a cannot be deleted, even by root, so it outlived every reset
  expect(reset).toMatch(/^chattr -R -i -a \/home\/learner\/lab \/tmp\b/m)
})

it("ends the processes a lesson left in its network namespaces before it deletes them", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const reset = l.addons.find((la) => la.addon.name === "linux-shell")?.addon.reset ?? ""
  // a server started with ip netns exec keeps its namespace, and its port, after the name is
  // deleted, out of sight of ip netns and of every later reset
  const kill = reset.search(/^for n in \$\(ip netns list \| awk '\{print \$1\}'\); do ip netns pids "\$n"; done \| xargs -r kill -9/m)
  expect(kill).toBeGreaterThan(-1)
  expect(reset.indexOf("ip -all netns delete")).toBeGreaterThan(kill)
})

it("resets the Kafka course's lab by stopping klab's topologies and putting the default node's data back", () => {
  const reset = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons.find((la) => la.addon.name === "kafka")?.addon.reset ?? ""
  // a cluster, a second cluster, Connect or a registry a lesson started must not survive into the next lesson
  const stop = reset.search(/^klab stop\b/m)
  expect(stop).toBeGreaterThan(-1)
  // and the default node comes back from the clean copy the install kept, so topics, ACLs and users are gone
  expect(reset.indexOf("/usr/local/share/sandbox/kafka")).toBeGreaterThan(stop)
})

it("installs the Redis course's application add-on after the TypeScript add-on whose node it needs", () => {
  const names = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons.map((la) => la.addon.name)
  // installs go in name order, and the install stops when there is no node yet
  expect(names.indexOf("typescript")).toBeGreaterThan(-1)
  expect(names.indexOf("typescript-redis")).toBeGreaterThan(names.indexOf("typescript"))
})

it("writes every add-on's scripts as plain sh and its settings as JSON, and the clean test skips the folders that change on their own", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  expect(l.addons.map((a) => a.addon.name)).toEqual([
    "c",
    "c-projects",
    "docker",
    "docker-tools",
    "git",
    "kafka",
    "kafka-cdc",
    "kafka-dev",
    "kafka-registry",
    "linux-kernel-src",
    "linux-lab",
    "linux-logins",
    "linux-net",
    "linux-services",
    "linux-shell",
    "linux-system",
    "linux-vm",
    "linux-vm-rh",
    "linux-x11",
    "nats",
    "netsim",
    "nginx",
    "nginx-apps",
    "nginx-compare",
    "rabbitmq",
    "redis",
    "redpanda",
    "rust",
    "sql",
    "typescript",
    "typescript-kafka",
    "typescript-redis",
  ])
  for (const la of l.addons) {
    const a = la.addon
    const scripts = { install: a.install, remove: a.remove, reset: a.reset ?? "", ready: a.ready.run }
    for (const [what, script] of Object.entries(scripts)) expect(`${a.name} ${what}: ${syntax(["-c", `set -e\n${script}`])}`).toBe(`${a.name} ${what}: 0`)
    // the programs written in sh; github-api is node's
    const sh = (f: (typeof la.files)[number]) => new TextDecoder().decode(f.content.subarray(0, 10)) === "#!/bin/sh\n"
    for (const f of la.files.filter((f) => (f.mode === 0o755 && sh(f)) || f.name.endsWith(".sh")))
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
    "/home/learner/.openvscode-server",
    "/home/learner/lab",
    "/var/lib/docker",
  ])
  expect(text).toContain("-name *-old -o -regex /etc/[^/]*-")
})

it("never runs an add-on's own programs in its remove, as the runner takes its files off first, and ends the VM's QEMU by name before its PID file goes", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const ran: string[] = []
  for (const la of l.addons) {
    const programs = la.files.filter((f) => f.mode === 0o755).map((f) => `/${f.name}`)
    const lines = la.addon.remove
      .split("\n")
      .map((s) => s.trim())
      .filter((s) => s && !s.startsWith("#"))
    for (const line of lines) for (const p of programs) if (line.includes(p) && !/^(rm|rmdir|pkill|pgrep) /.test(line)) ran.push(`${la.addon.name}: ${line}`)
  }
  expect(ran).toEqual([])
  // a QEMU left running keeps port 2222, and the next first boot on the node fails on it
  const remove = l.addons.find((a) => a.addon.name === "linux-vm")?.addon.remove ?? ""
  expect(remove).toContain("pkill -9 -x qemu-system-x86")
  expect(remove.indexOf("pkill -9 -x qemu-system-x86")).toBeLessThan(remove.indexOf("rm -rf /var/lib/vm /run/vm"))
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
  expect(r.addon.ready).toEqual({ run: "runuser -u learner -- rustc --version | cut -d' ' -f2", timeout: 120 })
  expect(r.addon.install).toContain("rustup/archive/1.29.1/")
  // the learner's: rustup with no toolchain, then each toolchain installed as the learner
  expect(r.addon.install).toContain("--default-toolchain none")
  expect(r.addon.install).toContain("toolchain install --no-self-update 1.99.0")
  expect(r.addon.install).toContain("toolchain install --no-self-update nightly-2026-10-11")
  expect(r.addon.install).toContain("if stash restore $keep; then")
  // a stash of root's Rust, from before the learner, seeds the first install, so nothing downloads again
  expect(r.addon.install).toContain("stash seed 's,^root/,home/learner/,'")
  expect(r.addon.install).toContain("stash save $keep")
  expect(r.addon.install).toContain("install -d -o learner -g learner /var/cache/sy-grade")
  expect(r.addon.install).not.toMatch(/nvim|neovim/i)
  expect(r.addon.install).not.toContain("/root/")
  expect(r.addon.remove).toContain("rm -rf /home/learner/.rustup /home/learner/.cargo /home/learner/.cache/miri")
  expect(r.addon.reset).not.toContain("/root/")
  expect(r.addon.reset).toContain("rustup override unset --path")
  // the two services it starts from start.d: the course's registry, and the PostgreSQL cluster the
  // applications part connects to, both the learner's own and both on 127.0.0.1
  expect(r.addon.install).toContain("/usr/local/lib/sandbox/start.d/rust")
  expect(r.addon.install).toContain("/usr/local/lib/sandbox/start.d/postgres")
  expect(r.addon.install).toContain("packages install sqlite3 postgresql postgresql-client")
  expect(r.addon.install).toContain("cargo install -q --locked sqlx-cli@0.9.0")
  // the reset drops what the learner's lessons made, and leaves the cluster itself alone
  expect(r.addon.reset).toContain('"$pgb/createdb" -h 127.0.0.1 -p 5432 learner')
  expect(r.addon.reset).not.toContain("/initdb")
  expect(r.addon.remove).toContain("rm -rf /var/lib/sy-registry /var/log/sy-registry.log /var/lib/sy-postgres")
  expect(r.files.map((f) => `${f.name} ${f.mode.toString(8)}`)).toEqual([
    "etc/profile.d/rust.sh 644",
    "home/learner/.gdbinit 644",
    "home/learner/.lldbinit 644",
    "opt/sy-crates/Cargo.lock 644",
    "opt/sy-crates/Cargo.toml 644",
    "opt/sy-crates/src/lib.rs 644",
    "usr/local/bin/sy-build 755",
    "usr/local/bin/sy-lint 755",
    "usr/local/bin/sy-run 755",
    "usr/local/bin/sy-test 755",
    "usr/local/lib/sandbox/rust-projects/extension/extension.js 644",
    "usr/local/lib/sandbox/rust-projects/extension/package.json 644",
    "usr/local/lib/sandbox/rust-projects/extension/projects.js 644",
    "usr/local/lib/sandbox/start.d/postgres 755",
    "usr/local/lib/sandbox/start.d/rust 755",
    "usr/local/lib/sandbox/sy-registry 755",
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
    "rust-analyzer.server.path": "/home/learner/.cargo/bin/rust-analyzer",
    "rust-analyzer.check.command": "clippy",
    "[rust]": { "editor.defaultFormatter": "rust-lang.rust-analyzer" },
    "[toml]": { "editor.defaultFormatter": "tamasfe.even-better-toml" },
  })
})

it("copies the project for sy-test by content and stamps changed files now, so an edit that keeps a file's size within the same second is still graded", () => {
  const r = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons.find((a) => a.addon.name === "rust")
  if (!r) throw new Error("the rust add-on is missing")
  const sytest = new TextDecoder().decode(r.files.find((f) => f.name === "usr/local/bin/sy-test")?.content ?? new Uint8Array())
  // rsync -a skips a file whose size and whole-second mtime match the copy's, and keeps the source's
  // mtime, which cargo can take for an old build input; --checksum compares content, and without -t a
  // copied file gets the time of the copy
  expect(sytest).toContain('rsync -rlpD --checksum --delete --exclude /target --exclude /.git "$root/" "$work/copy/"')
  expect(sytest).not.toMatch(/^rsync -a\b/m)
})

it("keeps the base's GNU coreutils when Rust comes on: a C toolchain without build-essential, which in 26.04 pulls in the Rust ones", () => {
  const r = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons.find((a) => a.addon.name === "rust")
  if (!r) throw new Error("the rust add-on is missing")
  for (const script of [r.addon.install, r.addon.remove]) {
    expect(script).not.toMatch(/^\s*(packages install|set --) .*\bbuild-essential\b/m)
    expect(script).toContain("gcc g++ make libc6-dev pkg-config libssl-dev gdb lldb valgrind musl-tools ripgrep")
  }
})

it("gives the Linux course's system modules their tools in linux-system: a C toolchain without build-essential, GnuPG, which the base no longer has, pivot_root and enosys, which the Docker add-on's remove purges, CUPS without systemd, and sfdisk", () => {
  const s = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons.find((a) => a.addon.name === "linux-system")
  if (!s) throw new Error("the linux-system add-on is missing")
  const list =
    "sysstat fio iotop-c strace lsof gdb gcc make libc6-dev rpm apt-utils gnupg uidmap util-linux-extra busybox-static xvfb xauth x11-apps x11-xserver-utils x11-utils x11vnc libglib2.0-bin cups cups-bsd fdisk xorriso restic aide suricata"
  const [install, remove] = [s.addon.install, s.addon.remove].map((script) =>
    script
      .split("\\\n")
      .join("")
      .split("\n")
      .map((l) => l.trim().split(/\s+/).join(" ")),
  )
  for (const lines of [install, remove]) expect(lines.filter((l) => /\bbuild-essential\b/.test(l) && /^packages /.test(l))).toEqual([])
  expect(install).toContainEqual(`packages install ${list.replace("cups-bsd", "cups-bsd dbus-x11")}`)
  expect(remove).toContainEqual(`packages remove ${list}`)
  // dbus-x11, purged by name while CUPS's dconf is still on, makes apt put dbus-user-session and
  // systemd in its place: it goes as pulled in, with the dconf that needs it
  expect(install.indexOf("apt-mark auto dbus-x11 >/dev/null")).toBeGreaterThan(install.findIndex((l) => l.startsWith("packages install ")))
  expect(remove.filter((l) => /\bdbus-x11\b/.test(l) && !l.startsWith("#"))).toEqual([])
})

it("builds the packages module's copy of part of Ubuntu's archive in /srv/ubuntu, fetches its downloads to /srv/downloads, and takes both off with linux-system", () => {
  const s = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons.find((a) => a.addon.name === "linux-system")
  if (!s) throw new Error("the linux-system add-on is missing")
  const lines = (script: string) =>
    script
      .split("\\\n")
      .join("")
      .split("\n")
      .map((l) => l.trim().split(/\s+/).join(" "))
  const [install, remove] = [lines(s.addon.install), lines(s.addon.remove)]
  const archive = s.files.find((f) => f.name === "usr/local/lib/sandbox/linux-archive")
  expect(archive?.mode).toBe(0o755)
  const builder = new TextDecoder().decode(archive?.content)
  // the three pockets a stock Ubuntu's sources name, each signed by a key whose secret half is deleted
  expect(builder).toContain('suites="resolute resolute-updates resolute-security"')
  expect(builder).toContain('--clearsign -o "dists/$s/InRelease"')
  expect(builder).toContain("/usr/share/keyrings/switchyard-archive-keyring.gpg")
  // apt-get download names a file with its version's epoch, xinetd_1%3a2.3.15…, where the pool has
  // none: the builder moves each download to the pool's name, and fetches again a copy that is empty
  expect(builder).toContain('mv "$cache/download/"*.deb "$cache/archive/${f##*/}"')
  expect(builder).toContain('if [ ! -s "$cache/archive/${f##*/}" ]; then')
  // apt-ftparchive is apt-utils', and the package lists are the ones packages install fetched
  const build = install.findIndex((l) => l.startsWith("linux-archive /srv/ubuntu "))
  expect(build).toBeGreaterThan(install.findIndex((l) => l.startsWith("packages install ")))
  for (const p of ["sl", "nginx", "sqlite3", "libsqlite3-0", "ed", "unattended-upgrades", "needrestart"]) expect(install[build].split(" ")).toContain(p)
  // and the security module's, installed in the lab machine, never the node: pam_pwquality's
  // postinst rewrites common-password, and xinetd starts where systemd runs
  for (const p of [
    "libpam-pwquality",
    "libpwquality1",
    "libpwquality-common",
    "libpwquality-tools",
    "libcrack2",
    "cracklib-runtime",
    "pamtester",
    "tcpd",
    "xinetd",
    "nmap",
    "nmap-common",
    "liblinear4",
    "liblua5.4-0",
    "libblas3",
  ])
    expect(install[build].split(" ")).toContain(p)
  for (const p of ["libpam-pwquality", "tcpd", "xinetd"]) expect(install.find((l) => l.startsWith("packages install "))?.split(" ")).not.toContain(p)
  // the downloads, pinned: GNU hello's release and its signature, and Rocky's tree with its key
  for (const sha of [
    "0d5f60154382fee10b114a1c34e785d8b1f492073ae2d3a6f7b147687b366aa0",
    "8f875bf880f56276d44389fee54d89a6e6cc3e79f58c011ad31ce7f91a3cc73a",
    "be8c4f070b696e64d8ce40e59a95a57e8b5c776f0015c2fd64e14b896622bdb4",
    "64767c9f59512c4982e284007d7c639eb5848f4f048d77f423802bcf03f4e85d",
    "0e369a1fa65ec95993653c63564510e333ab7b767633536518b1642231582c1e",
  ])
    expect(install.filter((l) => l.includes("$(get ") && l.includes(` ${sha})`)).length).toBe(1)
  // the key that signed hello, which the lab machine could not fetch
  expect(s.files.find((f) => f.name === "srv/downloads/hello-signer.asc")?.mode).toBe(0o644)
  expect(remove).toContainEqual("rm -rf /srv/ubuntu /srv/downloads /usr/share/keyrings/switchyard-archive-keyring.gpg")
})

it("installs locales with the lab machine, whose remove puts back the locale settings that its postinst moves and its purge deletes", () => {
  const lab = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons.find((a) => a.addon.name === "linux-lab")?.addon
  // locales in a second add-on had two copies of /etc/default/locale to put back, and whichever
  // came off last could leave the node with the other's
  const flat = (script = "") =>
    script
      .split("\\\n")
      .join("")
      .split(/[\s"]+/)
  expect(flat(lab?.install)).toContain("locales")
  expect(flat(lab?.remove)).toContain("locales")
})

it("makes /var/log/journal again without the ACLs the lab machine's tmpfs upper layer cannot copy up, so its journal can leave /run", () => {
  const install = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons.find((a) => a.addon.name === "linux-lab")?.addon.install ?? ""
  // with them, overlayfs refused every mkdir in the folder, and journald kept the journal volatile
  const remake = install.indexOf("rmdir /var/log/journal && mkdir -m 2755 /var/log/journal && chgrp systemd-journal /var/log/journal")
  expect(remake).toBeGreaterThan(install.indexOf("packages install systemd "))
  // only while it is empty, as the node leaves it: its journald never runs
  expect(install).toContain('if [ -d /var/log/journal ] && [ -z "$(ls -A /var/log/journal)" ]; then')
})

it("installs wtmpdb and lastlog2 in an add-on of their own, for last and lastlog2, which a stock 26.04 leaves out, and boots the lab machine with wtmpdb's boot record on", () => {
  const addons = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons
  const l = addons.find((a) => a.addon.name === "linux-logins")
  const lab = addons.find((a) => a.addon.name === "linux-lab")
  const flat = (script = "") =>
    script
      .split("\\\n")
      .join("")
      .split(/[\s"]+/)
  for (const p of ["wtmpdb", "libpam-wtmpdb", "lastlog2", "libpam-lastlog2"]) {
    expect(flat(l?.addon.install)).toContain(p)
    expect(flat(l?.addon.remove)).toContain(p)
    // not with the lab machine: their PAM lines and units would be in every later module's sandbox
    expect(flat(lab?.addon.install)).not.toContain(p)
  }
  // the units of KEEP's packages stay enabled in the machine: wtmpdb-update-boot.service writes the
  // reboot lines last shows
  const script = new TextDecoder().decode(lab?.files.find((f) => f.name === "usr/local/bin/lab")?.content)
  const keep = script.match(/^KEEP="([^"]*)"$/m)?.[1].split(" ") ?? []
  expect(keep).toContain("wtmpdb")
  // the node's logins write its databases, which the machine's / is an overlay on: it boots with
  // none of them
  const start = script.indexOf("\nprepare() {")
  const prepare = script.slice(start, script.indexOf("\n}\n", start))
  expect(prepare).toContain("rm -f $r/var/log/wtmp.db $r/var/lib/lastlog/lastlog2.db")
  // lastlog2's purge leaves its database, and with it the folder: the remove deletes it first
  const remove = l?.addon.remove ?? ""
  const db = remove.indexOf("rm -f /var/lib/lastlog/lastlog2.db")
  expect(db).toBeGreaterThan(-1)
  expect(db).toBeLessThan(remove.indexOf("packages remove "))
})

it("gives the networking modules their tools in linux-net, with the packages of other add-ons that they need, and answers tshark's and iperf3's questions before the install", () => {
  const net = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons.find((a) => a.addon.name === "linux-net")?.addon
  const flat = (script = "") =>
    script
      .split("\\\n")
      .join("")
      .split("\n")
      .map((l) => l.trim().split(/\s+/).join(" "))
  const [install, remove] = [flat(net?.install), flat(net?.remove)]
  const mine = remove.find((l) => l.startsWith('mine="'))?.slice(6, -1) ?? ""
  for (const p of [
    "tcpdump",
    "tshark",
    "nftables",
    "iptables",
    "conntrack",
    "ipvsadm",
    "wireguard-tools",
    "frr",
    "network-manager",
    "netplan.io",
    "ifupdown",
    "net-tools",
    "ulogd2",
  ])
    expect(mine.split(" ")).toContain(p)
  // tcpdump, FRR, NetworkManager and netplan need systemd, FRR's logrotate a cron and FRR lsof, which
  // linux-lab and linux-system ask for: named here too, the packages helper leaves them while this
  // add-on is on, where their removes would have purged them and taken these with them
  for (const p of ["systemd", "dbus", "cron", "logrotate", "lsof"]) expect(mine.split(" ")).toContain(p)
  expect(install).toContainEqual(`packages install ${mine}`)
  // the questions answered no: captures and servers run in namespaces, which take sudo anyway
  const seed = install.findIndex((l) => l.endsWith("| debconf-set-selections"))
  expect(install[seed]).toContain("'iperf3 iperf3/start_daemon boolean false'")
  expect(install.slice(seed - 1, seed + 1).join(" ")).toContain("'wireshark-common wireshark-common/install-setuid boolean false'")
  expect(seed).toBeLessThan(install.findIndex((l) => l.startsWith("packages install ")))
  // ifupdown's postinst writes /etc/network/interfaces, which its purge leaves as the admin's: the
  // remove deletes it when the install found none, once ifupdown is gone
  const none = install.indexOf("if [ ! -e /etc/network/interfaces ]; then : >$s/no-interfaces; fi")
  expect([none > -1, none < install.findIndex((l) => l.startsWith("packages install "))]).toEqual([true, true])
  const back = remove.indexOf(`if [ -f $s/no-interfaces ] && [ "$(dpkg-query -W -f='\${db:Status-Status}' ifupdown 2>/dev/null)" != installed ]; then`)
  expect(back).toBeGreaterThan(remove.findIndex((l) => l.startsWith("packages remove ")))
  expect(remove.slice(back + 1, back + 3)).toEqual(["rm -f /etc/network/interfaces", "rmdir /etc/network 2>/dev/null || :"])
})

it("leaves to apt a linux-net package that one from outside it depends on, as Docker's held docker-ce does on iptables, and to the packages helper the ones another add-on asked for", () => {
  const remove = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons.find((a) => a.addon.name === "linux-net")?.addon.remove ?? ""
  const from = remove.indexOf('mine="')
  const to = remove.indexOf("\n", remove.indexOf("packages remove $going"))
  expect([from > -1, to > from]).toEqual([true, true])
  const mine = remove.slice(from + 6, remove.indexOf('"', from + 6)).split(/\s+/)
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "sy-net-"))
  try {
    const bin = path.join(dir, "bin")
    const state = path.join(dir, "packages")
    fs.mkdirSync(bin)
    fs.mkdirSync(state)
    // what each add-on asked for: Docker's tools tcpdump and nftables too
    fs.writeFileSync(path.join(state, "linux-net"), `${mine.join("\n")}\n`)
    fs.writeFileSync(path.join(state, "docker-tools"), "nftables\ntcpdump\n")
    const stub = (name: string, body: string) => fs.writeFileSync(path.join(bin, name), `#!/bin/sh\necho "${name} $*" >>"$LOG"\n${body}\n`, { mode: 0o755 })
    // apt 3.2 will not purge iptables while the docker-ce that the Docker add-on holds needs it, and
    // says so with status 100; nmap's purge would take zenmap, installed by hand; ethtool's takes
    // nothing else, and tcpdump's would take nothing either
    stub(
      "apt-get",
      `case "$*" in
"-s purge iptables") echo 'E: Unable to satisfy dependencies. Reached two conflicting assignments:' >&2; exit 100 ;;
"-s purge nmap") printf 'Purg nmap [1]\\nPurg zenmap [2]\\n' ;;
"-s purge ethtool") printf 'Purg ethtool [1]\\n' ;;
esac`,
    )
    stub("apt-mark", `if [ "$1" = showmanual ]; then printf 'docker-ce\\nethtool\\niptables\\nnftables\\nnmap\\ntcpdump\\nzenmap\\n'; fi`)
    stub("packages", "")
    const log = path.join(dir, "log")
    const r = Bun.spawnSync(["sh", "-c", remove.slice(from, to)], {
      env: { PATH: `${bin}:${process.env.PATH}`, LOG: log, SANDBOX_PACKAGES_STATE: state, SANDBOX_CACHE: "/var/cache/switchyard/linux-net" },
      stdout: "pipe",
      stderr: "pipe",
    })
    expect(`${r.exitCode} ${r.stderr.toString().trim()}`.trim()).toBe("0")
    const calls = fs.readFileSync(log, "utf8").trim().split("\n")
    // nmap and iptables stay, pulled in, for the autoremove after zenmap and docker-ce to take;
    // Docker's tools' two are named, for the helper to leave
    expect(calls.filter((c) => c.startsWith("apt-mark auto"))).toEqual(["apt-mark auto nmap", "apt-mark auto iptables"])
    expect(calls.filter((c) => c.startsWith("packages "))).toEqual([`packages remove ${mine.filter((p) => p !== "nmap" && p !== "iptables").join(" ")}`])
    // the claimed ones are not even simulated
    expect(calls.filter((c) => /purge (nftables|tcpdump)$/.test(c))).toEqual([])
  } finally {
    fs.rmSync(dir, { recursive: true, force: true })
  }
})

it("leaves to apt a docker-tools package that Docker's held docker-ce needs, as apt 3.2 refuses to purge nftables beside it, with linux-net's block", () => {
  const addons = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons
  const [tools, net] = ["docker-tools", "linux-net"].map((n) => addons.find((a) => a.addon.name === n)?.addon)
  const block = (script = "") => {
    const at = script.indexOf("\nstate=${SANDBOX_PACKAGES_STATE:-/var/lib/sandbox/packages}\n")
    return at < 0 ? "" : script.slice(at + 1, script.indexOf("packages remove $going", at) + "packages remove $going".length)
  }
  // the same in both, which tells its own claims from the others' by the add-on's cache
  expect(block(tools?.remove)).not.toBe("")
  expect(block(tools?.remove)).toBe(block(net?.remove))
  const remove = tools?.remove ?? ""
  const from = remove.indexOf('mine="')
  const mine = remove.slice(from + 6, remove.indexOf('"', from + 6)).split(/\s+/)
  // the packages the install asked for, version pins off
  const install = (tools?.install ?? "")
    .split("\\\n")
    .join("")
    .split("\n")
    .find((l) => l.trim().startsWith("packages install "))
  expect(mine).toEqual(
    install
      ?.trim()
      .split(/\s+/)
      .slice(2)
      .map((p) => p.replace(/=.*/, "")) ?? [],
  )
  // tcpdump and the OpenSSH server need the systemd linux-lab and linux-net ask for, and purge as
  // they come off: named here, it stays while Docker's tools are on
  expect(mine).toContain("systemd")
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "sy-tools-"))
  try {
    const bin = path.join(dir, "bin")
    const state = path.join(dir, "packages")
    fs.mkdirSync(bin)
    fs.mkdirSync(state)
    // linux-net, still on, asked for tcpdump and conntrack too
    fs.writeFileSync(path.join(state, "docker-tools"), `${mine.join("\n")}\n`)
    fs.writeFileSync(path.join(state, "linux-net"), "conntrack\ntcpdump\n")
    const stub = (name: string, body: string) => fs.writeFileSync(path.join(bin, name), `#!/bin/sh\necho "${name} $*" >>"$LOG"\n${body}\n`, { mode: 0o755 })
    // apt 3.2 will not purge nftables while the docker-ce that the Docker add-on holds needs it;
    // every other purge takes only the package named
    stub(
      "apt-get",
      `case "$*" in
"-s purge nftables") echo 'E: Unable to satisfy dependencies. Reached two conflicting assignments:' >&2; exit 100 ;;
"-s purge "*) echo "Purg $3 [1]" ;;
esac`,
    )
    stub("apt-mark", `if [ "$1" = showmanual ]; then printf 'docker-ce\\n${mine.join("\\n")}\\n'; fi`)
    stub("packages", "")
    const log = path.join(dir, "log")
    const r = Bun.spawnSync(["sh", "-c", remove.slice(from, remove.indexOf("packages remove $going") + "packages remove $going".length)], {
      env: { PATH: `${bin}:${process.env.PATH}`, LOG: log, SANDBOX_PACKAGES_STATE: state, SANDBOX_CACHE: "/var/cache/switchyard/docker-tools" },
      stdout: "pipe",
      stderr: "pipe",
    })
    expect(`${r.exitCode} ${r.stderr.toString().trim()}`.trim()).toBe("0")
    const calls = fs.readFileSync(log, "utf8").trim().split("\n")
    // nftables stays, pulled in, for the autoremove after docker-ce to take; the rest are named,
    // linux-net's two for the helper to leave
    expect(calls.filter((c) => c.startsWith("apt-mark auto"))).toEqual(["apt-mark auto nftables"])
    expect(calls.filter((c) => c.startsWith("packages "))).toEqual([`packages remove ${mine.filter((p) => p !== "nftables").join(" ")}`])
    expect(calls.filter((c) => /purge (conntrack|tcpdump)$/.test(c))).toEqual([])
  } finally {
    fs.rmSync(dir, { recursive: true, force: true })
  }
})

it("gives the network services modules their servers in linux-services, with the packages of other add-ons that they need, answers Postfix's, slapd's and Samba's questions before the install, and keeps the image's own pebble", () => {
  const addons = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons
  const [services, net] = ["linux-services", "linux-net"].map((n) => addons.find((a) => a.addon.name === n)?.addon)
  const flat = (script = "") =>
    script
      .split("\\\n")
      .join("")
      .split("\n")
      .map((l) => l.trim().split(/\s+/).join(" "))
  const [install, remove] = [flat(services?.install), flat(services?.remove)]
  const mine = (remove.find((l) => l.startsWith('mine="'))?.slice(6, -1) ?? "").split(" ")
  for (const p of [
    "bind9",
    "unbound",
    "dnsmasq",
    "kea-dhcp4-server",
    "kea-dhcp6-server",
    "radvd",
    // ISC's DHCP server, relay and client, which LPI names and 26.04 still has in universe, and
    // dhcpcd, the client Ubuntu's installer uses: the DHCP module runs them beside Kea
    "isc-dhcp-server",
    "isc-dhcp-relay",
    "isc-dhcp-client",
    "dhcpcd-base",
    "apache2",
    // PHP's FastCGI server, for Apache's proxy_fcgi and nginx's fastcgi_pass: mod_php would switch
    // Apache to the prefork MPM the web module teaches beside event
    "php-fpm",
    "nginx",
    "haproxy",
    "squid",
    "samba",
    // the kernel's SMB client's mount.cifs, winbindd, and samba-tool, which python3-samba carries,
    // for the Samba lessons; and an FTP client, tnftp, for the FTP lesson's active and passive modes
    "cifs-utils",
    "winbind",
    "python3-samba",
    "nfs-kernel-server",
    "autofs",
    "vsftpd",
    "tnftp",
    "postfix",
    // mail and mailx, the mail client LPI names, which no package here brings
    "bsd-mailx",
    "dovecot-imapd",
    "dovecot-sieve",
    "slapd",
    "sssd-ldap",
    // the words pam_pwquality checks passwords against, which libpam-sss pulls in: apt leaves them
    // out as only a Recommends, and every passwd and chpasswd said "error loading dictionary"
    "cracklib-runtime",
    "openvpn",
    "easy-rsa",
    "strongswan-swanctl",
    "certbot",
    "pebble",
    "fail2ban",
    "ufw",
    "firewalld",
  ])
    expect(mine).toContain(p)
  // Pure-FTPd conflicts with every other ftp-server, vsftpd among them: only downloaded, for its
  // lesson to install in the lab machine
  expect(mine).not.toContain("pure-ftpd")
  // what they need of the packages other add-ons ask for: named here too, the packages helper
  // leaves them while this add-on is on, where those add-ons' removes would have purged them and
  // taken these with them. firewalld's polkitd needs a logind, libpam-systemd; ufw iptables; and
  // apache2 its apache2-utils, which Docker's tools ask for
  for (const p of ["systemd", "dbus", "libpam-systemd", "cron", "logrotate", "iptables", "apache2-utils"]) expect(mine).toContain(p)
  expect(install).toContainEqual(`packages install ${mine.join(" ")}`)
  const at = install.findIndex((l) => l.startsWith("packages install "))
  // Postfix is left unconfigured, which would otherwise write the node's name into main.cf, and
  // slapd makes the lab's directory, dc=lab,dc=test, whose purge takes its database
  const seed = install.findIndex((l) => l.endsWith("| debconf-set-selections"))
  const seeds = install[seed] ?? ""
  for (const q of [
    "'postfix postfix/main_mailer_type select No configuration'",
    "'slapd slapd/domain string lab.test'",
    "'slapd slapd/purge_database boolean true'",
    "'samba-common samba-common/dhcp boolean false'",
  ])
    expect(seeds).toContain(q)
  expect([seed > -1, seed < at]).toEqual([true, true])
  // the image's /usr/bin/pebble is Canonical's service manager, from the rock layer of the Ubuntu
  // image, which no package owns, so dpkg writes the ACME server over it: kept before, put back after
  const keep = install.indexOf("if [ -f /usr/bin/pebble ] && ! dpkg -S /usr/bin/pebble >/dev/null 2>&1; then cp -p /usr/bin/pebble $s/pebble; fi")
  expect([keep > -1, keep < at]).toEqual([true, true])
  const back = remove.indexOf("if [ -f $s/pebble ] && [ ! -e /usr/bin/pebble ]; then cp -p $s/pebble /usr/bin/pebble; fi")
  expect(back).toBeGreaterThan(remove.findIndex((l) => l.startsWith("packages remove ")))
  // linux-net's block, which leaves iptables to apt beside Docker's held docker-ce
  const block = (script = "") => {
    const from = script.indexOf("\nstate=${SANDBOX_PACKAGES_STATE:-/var/lib/sandbox/packages}\n")
    return from < 0 ? "" : script.slice(from + 1, script.indexOf("packages remove $going", from) + "packages remove $going".length)
  }
  expect(block(services?.remove)).not.toBe("")
  expect(block(services?.remove)).toBe(block(net?.remove))
})

it("purges the systemd-sysv that firewalld's logind pulls in before linux-services' packages, unless an add-on still on asked for what that takes, or a package installed by hand needs it", () => {
  const remove = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons.find((a) => a.addon.name === "linux-services")?.addon.remove ?? ""
  const mine = remove.slice(0, remove.indexOf("\n", remove.indexOf('mine="')))
  const from = remove.indexOf(`if [ "$(dpkg-query -W -f='\${db:Status-Status}' systemd-sysv 2>/dev/null)" = installed ]; then`)
  const to = remove.indexOf("\nfi\n", from) + 4
  expect([from > -1, from < remove.indexOf("\nstate=${SANDBOX_PACKAGES_STATE:-/var/lib/sandbox/packages}\n")]).toEqual([true, true])
  const run = (claims: Record<string, string>, purges: string, auto: string) => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "sy-services-"))
    try {
      const bin = path.join(dir, "bin")
      const state = path.join(dir, "packages")
      fs.mkdirSync(bin)
      fs.mkdirSync(state)
      for (const [a, ps] of Object.entries(claims)) fs.writeFileSync(path.join(state, a), ps)
      const stub = (name: string, body: string) => fs.writeFileSync(path.join(bin, name), `#!/bin/sh\necho "${name} $*" >>"$LOG"\n${body}\n`, { mode: 0o755 })
      // the purge took libpam-systemd and firewalld, when it ran
      stub(
        "dpkg-query",
        `case "$*" in *" systemd-sysv") echo installed ;; *) printf 'libpam-systemd not-installed\\nfirewalld not-installed\\nbind9 installed\\n' ;; esac`,
      )
      stub("apt-get", `if [ "$*" = "-s purge systemd-sysv" ]; then printf '${purges}'; fi`)
      stub("apt-mark", `if [ "$1" = showauto ]; then printf '${auto}'; fi`)
      const log = path.join(dir, "log")
      const r = Bun.spawnSync(["sh", "-c", `${mine}\n${remove.slice(from, to)}\necho "mine:$mine"`], {
        env: { PATH: `${bin}:${process.env.PATH}`, LOG: log, SANDBOX_PACKAGES_STATE: state, SANDBOX_CACHE: "/var/cache/switchyard/linux-services" },
        stdout: "pipe",
        stderr: "pipe",
      })
      const purged = fs
        .readFileSync(log, "utf8")
        .split("\n")
        .filter((c) => c.startsWith("apt-get purge "))
      const left = r.stdout
        .toString()
        .split("\n")
        .find((l) => l.startsWith("mine:"))
      return `${r.exitCode} ${purged.join("; ")} ${r.stderr.toString().trim()} ${left === `mine:${full}` ? "mine as it was" : left}`.trim()
    } finally {
      fs.rmSync(dir, { recursive: true, force: true })
    }
  }
  const full = mine.slice(6, -1)
  const purges = "Purg systemd-sysv [259]\\nPurg libpam-systemd [259]\\nPurg polkitd [127]\\nPurg firewalld [2.3.1]\\n"
  const auto = "systemd-sysv\\npolkitd\\npython3-firewall\\n"
  // alone: what goes is its own, or what apt pulled in for it, and the rest of the remove asks apt
  // only about the ones still installed, as apt knows nothing of a package it purged
  expect(run({ "linux-services": "firewalld\nlibpam-systemd\n" }, purges, auto)).toBe("0 apt-get purge -y -q --allow-remove-essential systemd-sysv  mine:bind9")
  // linux-lab, still on, asked for libpam-systemd for the shell lab opens
  expect(run({ "linux-services": "firewalld\nlibpam-systemd\n", "linux-lab": "systemd\nlibpam-systemd\n" }, purges, auto)).toBe(
    "0  Leaving systemd-sysv: purging it would take libpam-systemd mine as it was",
  )
  // a package installed by hand, which no add-on asked for, needs the logind too
  expect(run({ "linux-services": "firewalld\nlibpam-systemd\n" }, `${purges}Purg gdm3 [49]\\n`, auto)).toBe(
    "0  Leaving systemd-sysv: purging it would take gdm3 mine as it was",
  )
})

it("takes off the permission overrides linux-services' installs made, Dovecot's and Kea's, once their purges took the paths and before the accounts they name go", () => {
  const services = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons.find((a) => a.addon.name === "linux-services")?.addon
  const [install, remove] = [services?.install ?? "", services?.remove ?? ""]
  // dpkg's list as it is before the installs, kept beside the copy of the accounts
  const keep = install.indexOf("\n  dpkg-statoverride --list >$s/statoverride || :\n")
  expect([keep > install.indexOf("if [ ! -d $s ]; then"), keep < install.indexOf("packages install ")]).toEqual([true, true])
  // dpkg stops on an override for an account that is gone, as Kea's _kea is once userdel runs
  const from = remove.indexOf("dpkg-statoverride --list | while read -r u g m p; do")
  const to = remove.indexOf("\n  done\n", from) + "\n  done\n".length
  expect([from > remove.indexOf("packages remove $going"), to < remove.indexOf('userdel "$u"')]).toEqual([true, true])
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "sy-overrides-"))
  try {
    const bin = path.join(dir, "bin")
    for (const d of [bin, path.join(dir, "s"), path.join(dir, "srv")]) fs.mkdirSync(d)
    // one from before the installs, whose path is gone as well; Dovecot's and Kea's, whose purges
    // took their paths; and one whose path is still there
    fs.writeFileSync(path.join(dir, "s", "statoverride"), `root root 755 ${dir}/old\n`)
    fs.writeFileSync(
      path.join(dir, "list"),
      [`root root 755 ${dir}/old`, `root root 700 ${dir}/etc/dovecot/private`, `_kea _kea 750 ${dir}/etc/kea`, `root root 750 ${dir}/srv`, ""].join("\n"),
    )
    fs.writeFileSync(path.join(bin, "dpkg-statoverride"), `#!/bin/sh\nif [ "$1" = --list ]; then cat "$LIST"; else echo "$*" >>"$LOG"; fi\n`, { mode: 0o755 })
    const log = path.join(dir, "log")
    const r = Bun.spawnSync(["sh", "-ec", `s=${dir}/s\n${remove.slice(from, to)}`], {
      env: { PATH: `${bin}:${process.env.PATH}`, LIST: path.join(dir, "list"), LOG: log },
      stdout: "pipe",
      stderr: "pipe",
    })
    expect(`${r.exitCode} ${r.stderr.toString()}`).toBe("0 ")
    expect(fs.readFileSync(log, "utf8")).toBe(`--remove ${dir}/etc/dovecot/private\n--remove ${dir}/etc/kea\n`)
  } finally {
    fs.rmSync(dir, { recursive: true, force: true })
  }
})

it("downloads Pure-FTPd, which conflicts with vsftpd, with what it needs that the node lacks, to /srv/pure-ftpd for its lesson to install in the lab machine, and deletes them with linux-services", () => {
  const services = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons.find((a) => a.addon.name === "linux-services")?.addon
  const [install, remove] = [services?.install ?? "", services?.remove ?? ""]
  const from = install.indexOf("\no=")
  const to = install.indexOf("download -q $need)", from) + "download -q $need)".length
  expect([from > install.indexOf("packages install "), to > from + "download -q $need)".length]).toEqual([true, true])
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "sy-pure-ftpd-")))
  try {
    const bin = path.join(dir, "bin")
    fs.mkdirSync(bin)
    fs.mkdirSync(path.join(dir, "srv", "pure-ftpd"), { recursive: true })
    fs.writeFileSync(path.join(dir, "srv", "pure-ftpd", "old.deb"), "")
    // apt in the node, with linux-services on, would take vsftpd off for it
    const sim =
      "Remv vsftpd [3.0.5-0ubuntu5]\\nInst openbsd-inetd (0.20221205-3 Ubuntu:26.04/resolute [arm64])\\nInst pure-ftpd-common (1.0.50-2.2build4 Ubuntu:26.04/resolute [all])\\nInst pure-ftpd (1.0.50-2.2build4 Ubuntu:26.04/resolute [arm64])\\nConf openbsd-inetd (0.20221205-3 Ubuntu:26.04/resolute [arm64])\\n"
    fs.writeFileSync(path.join(bin, "apt-get"), `#!/bin/sh\necho "$PWD $*" >>"$LOG"\ncase "$*" in *" -s install "*) printf '${sim}' ;; esac\n`, { mode: 0o755 })
    const log = path.join(dir, "log")
    const r = Bun.spawnSync(["sh", "-ec", install.slice(from + 1, to).replaceAll("/srv/", `${dir}/srv/`)], {
      cwd: dir,
      env: { PATH: `${bin}:${process.env.PATH}`, LOG: log, SANDBOX_CACHE: `${dir}/cache` },
      stdout: "pipe",
      stderr: "pipe",
    })
    expect(`${r.exitCode} ${r.stderr.toString()}`).toBe("0 ")
    const o = `-o Dir::Cache::archives=${dir}/cache/apt/ -o Dir::State::Lists=${dir}/cache/lists/`
    expect(fs.readFileSync(log, "utf8").split("\n")).toEqual([
      `${dir} ${o} -s install --no-install-recommends pure-ftpd`,
      `${dir}/srv/pure-ftpd ${o} download -q openbsd-inetd pure-ftpd-common pure-ftpd`,
      "",
    ])
    // a download from an earlier install is gone
    expect(fs.readdirSync(path.join(dir, "srv", "pure-ftpd"))).toEqual([])
  } finally {
    fs.rmSync(dir, { recursive: true, force: true })
  }
  expect(remove.split("\n")).toContain("rm -rf /srv/pure-ftpd")
})

it("turns off firewalld's IPv6 reverse-path filter after the install, whose rule needs nftables' fib in the inet family, which the node's kernel lacks", () => {
  const install = (get(loadProfiles(findRoot(import.meta.dir)), "linux").addons.find((a) => a.addon.name === "linux-services")?.addon.install ?? "").split("\n")
  // GNU sed's -i, the node's: the purge takes the edited conffile as it takes the stock one
  const off = install.indexOf("sed -i 's/^IPv6_rpfilter=.*/IPv6_rpfilter=no/' /etc/firewalld/firewalld.conf")
  expect(off).toBeGreaterThan(install.findIndex((l) => l.startsWith("packages install ")))
})

it("deletes what linux-services' packages' scripts leave behind once those packages are gone: slapd's dump of the lab's directory, nginx's welcome page, and Dovecot's and the XML catalog's emptied folders", () => {
  const remove = (get(loadProfiles(findRoot(import.meta.dir)), "linux").addons.find((a) => a.addon.name === "linux-services")?.addon.remove ?? "").split("\n")
  const purge = remove.findIndex((l) => l.startsWith("packages remove "))
  const dump = remove.indexOf(`if [ "$(dpkg-query -W -f='\${db:Status-Status}' slapd 2>/dev/null)" != installed ]; then rm -rf /var/backups/slapd-*; fi`)
  const page = remove.indexOf(`if [ "$(dpkg-query -W -f='\${db:Status-Status}' nginx-common 2>/dev/null)" != installed ]; then`)
  const folders = remove.indexOf("rmdir /etc/dovecot/conf.d /etc/dovecot 2>/dev/null || :")
  // xml-core's, which polkitd also owns: purged before polkitd, it finds polkitd's catalog still there
  const catalogs = remove.indexOf("rmdir /etc/xml 2>/dev/null || :")
  for (const at of [dump, page, folders, catalogs]) expect(at).toBeGreaterThan(purge)
  expect(remove.slice(page + 1, page + 4)).toEqual(["  rm -f /var/www/html/index.nginx-debian.html", "  rmdir /var/www/html /var/www 2>/dev/null || :", "fi"])
})

it("gives the DNS module systemd-resolved in linux-services alone, so only its lab machines boot it, and deletes the copy of the node's resolv.conf its install leaves in /run", () => {
  const addons = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons
  const packages = (n: string) =>
    (addons.find((a) => a.addon.name === n)?.addon.install ?? "")
      .split("\\\n")
      .join("")
      .split("\n")
      .filter((l) => l.trim().startsWith("packages install "))
      .flatMap((l) => l.trim().split(/\s+/).slice(2))
  expect(packages("linux-services")).toContain("systemd-resolved")
  // the machines of the modules before it, whose outputs were captured without it
  for (const n of ["linux-lab", "linux-net"]) expect(packages(n)).not.toContain("systemd-resolved")
  // its postinst copies the node's resolv.conf to /run/systemd/resolve before it fails to replace
  // the file Docker mounts; the manifest leaves /run out, so no clean test sees the copy
  const remove = (addons.find((a) => a.addon.name === "linux-services")?.addon.remove ?? "").split("\n")
  const copy = remove.indexOf(
    `if [ "$(dpkg-query -W -f='\${db:Status-Status}' systemd-resolved 2>/dev/null)" != installed ]; then rm -rf /run/systemd/resolve; fi`,
  )
  expect(copy).toBeGreaterThan(remove.findIndex((l) => l.startsWith("packages remove ")))
})

it("gives the DNS module's lab machines their internet with dns-lab, which refuses to run anywhere but in a machine systemd boots", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const lab = l.addons.find((la) => la.addon.name === "linux-services")?.files.find((f) => f.name === "usr/local/lib/lab/dns-lab")
  expect(lab?.mode).toBe(0o755)
  const lines = new TextDecoder().decode(lab?.content).split("\n")
  // in the node it would rewrite the resolv.conf Docker mounts and start a named beside the learner's
  const guard = lines.findIndex((s) => s.startsWith('[ "$(cat /proc/1/comm 2>/dev/null)" = systemd ] ||'))
  expect(guard).toBeGreaterThan(-1)
  expect(guard).toBeLessThan(lines.findIndex((s) => /^\s*(ip|rm|systemctl|printf|cat|install|mkdir) /.test(s)))
  // the runner deletes an add-on's files and leaves their folders; the base has no /usr/local/lib/lab
  const remove = (l.addons.find((la) => la.addon.name === "linux-services")?.addon.remove ?? "").split("\n")
  expect(remove).toContain("rmdir /usr/local/lib/lab 2>/dev/null || :")
})

it("has dns-lab write the lab machine's resolv.conf as a file of its own, when a lesson left it a link to systemd-resolved's", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const lab = l.addons.find((la) => la.addon.name === "linux-services")?.files.find((f) => f.name === "usr/local/lib/lab/dns-lab")
  const lines = new TextDecoder().decode(lab?.content).split("\n")
  // through the link, the write lands in resolved's stub-resolv.conf, which resolved writes over
  const write = lines.findIndex((s) => s.includes(">/etc/resolv.conf"))
  expect(write).toBeGreaterThan(-1)
  expect(lines.slice(0, write).map((s) => s.trim())).toContain("rm -f /etc/resolv.conf")
})

it("has dns-lab put named's options and zones back as the package has them in both modes, so a lesson starts from the same named whatever the last lesson or task left", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const lab = l.addons.find((la) => la.addon.name === "linux-services")?.files.find((f) => f.name === "usr/local/lib/lab/dns-lab")
  const lines = new TextDecoder().decode(lab?.content).split("\n")
  const zones = lines.indexOf('if [ "$what" = zones ]; then')
  expect(zones).toBeGreaterThan(-1)
  for (const f of ["named.conf.options", "named.conf.local"]) {
    const write = lines.findIndex((s) => s.includes(`>/etc/bind/${f}`) || s.startsWith(`keep /etc/bind/${f} `))
    expect(write).toBeGreaterThan(-1)
    expect(write).toBeLessThan(zones)
  }
  // the zone files the lessons write, and the copies and journals named keeps of them
  expect(lines.slice(0, zones)).toContain("rm -f /etc/bind/db.* /var/cache/bind/db.* /var/lib/bind/db.*")
})

it("gives the DHCP module's lab machines their LAN with dhcp-lab, which refuses to run anywhere but in a machine systemd boots", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const lab = l.addons.find((la) => la.addon.name === "linux-services")?.files.find((f) => f.name === "usr/local/lib/lab/dhcp-lab")
  expect(lab?.mode).toBe(0o755)
  const lines = new TextDecoder().decode(lab?.content).split("\n")
  // in the node it would make a bridge and namespaces in the node's own network
  const guard = lines.findIndex((s) => s.startsWith('[ "$(cat /proc/1/comm 2>/dev/null)" = systemd ] ||'))
  expect(guard).toBeGreaterThan(-1)
  expect(guard).toBeLessThan(lines.findIndex((s) => /^\s*(ip|rm|systemctl|printf|cat|install|mkdir|cp|sed) /.test(s)))
})

it("has dhcp-lab give each client namespace a dhclient and a dhcpcd that keep their DNS servers to the namespace, where the machine's would hand them to its systemd-resolved", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const lab = l.addons.find((la) => la.addon.name === "linux-services")?.files.find((f) => f.name === "usr/local/lib/lab/dhcp-lab")
  const text = new TextDecoder().decode(lab?.content)
  // resolved's hooks call resolvectl with the namespace's ifindex, which names another of the
  // machine's links; dhcpcd's hook calls resolvconf, which is resolvectl too
  expect(text).toContain("rm -f /etc/netns/$p/dhcp/dhclient-enter-hooks.d/resolved-enter /etc/netns/$p/dhcp/dhclient-exit-hooks.d/resolved")
  expect(text).toContain("env resolvconf=none")
  // an empty resolv.conf of its own, which ip netns exec puts over the machine's for the clients to write
  expect(text).toContain(": >/etc/netns/$p/resolv.conf")
})

it("gives the web module's lab machines their clients and back ends with web-lab, which refuses to run anywhere but in a machine systemd boots", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const files = l.addons.find((la) => la.addon.name === "linux-services")?.files
  const lab = files?.find((f) => f.name === "usr/local/lib/lab/web-lab")
  expect(lab?.mode).toBe(0o755)
  const lines = new TextDecoder().decode(lab?.content).split("\n")
  // in the node it would make bridges and namespaces in the node's own network, and a unit in its /etc
  const guard = lines.findIndex((s) => s.startsWith('[ "$(cat /proc/1/comm 2>/dev/null)" = systemd ] ||'))
  expect(guard).toBeGreaterThan(-1)
  expect(guard).toBeLessThan(lines.findIndex((s) => /^\s*(ip|rm|systemctl|printf|cat|install|mkdir|cp|sed) /.test(s)))
  // each back end runs in its own namespace, as a unit a lesson can stop and start again
  expect(lines).toContain("NetworkNamespacePath=/run/netns/%i")
  expect(lines).toContain("ExecStart=/usr/bin/python3 /usr/local/lib/lab/backend %i")
  expect(files?.find((f) => f.name === "usr/local/lib/lab/backend")?.mode).toBe(0o755)
})

it("gives the TLS module's lab machines a CA, certificates and an ACME server with tls-lab, which refuses to run anywhere but in a machine systemd boots", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const lab = l.addons.find((la) => la.addon.name === "linux-services")?.files.find((f) => f.name === "usr/local/lib/lab/tls-lab")
  expect(lab?.mode).toBe(0o755)
  const lines = new TextDecoder().decode(lab?.content).split("\n")
  // in the node it would write a CA into /srv and a unit into the node's own /etc
  const guard = lines.findIndex((s) => s.startsWith('[ "$(cat /proc/1/comm 2>/dev/null)" = systemd ] ||'))
  expect(guard).toBeGreaterThan(-1)
  expect(guard).toBeLessThan(lines.findIndex((s) => /^\s*(ip|rm|systemctl|printf|cat|install|mkdir|cp|sed|openssl) /.test(s)))
  // the CA is made once: a second run would give every certificate a new issuer the lesson's trust lacks
  expect(lines).toContain("[ -f $r/ca.crt ] || root")
  // Pebble answers at once and takes every nonce, so a lesson's certbot runs as fast, and prints the same, each time
  expect(lines).toContain("Environment=PEBBLE_VA_NOSLEEP=1 PEBBLE_WFE_NONCEREJECT=0")
  expect(lines).toContain("ExecStart=/usr/bin/pebble -config /etc/pebble/pebble-config.json")
})

it("gives the file-sharing module's lab machines disks NFS can export with file-lab, which refuses to run anywhere but in a machine systemd boots", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const lab = l.addons.find((la) => la.addon.name === "linux-services")?.files.find((f) => f.name === "usr/local/lib/lab/file-lab")
  expect(lab?.mode).toBe(0o755)
  const text = new TextDecoder().decode(lab?.content)
  const lines = text.split("\n")
  // in the node it would mount over the node's own /srv and start an NFS server in the node's network
  const guard = lines.findIndex((s) => s.startsWith('[ "$(cat /proc/1/comm 2>/dev/null)" = systemd ] ||'))
  expect(guard).toBeGreaterThan(-1)
  expect(guard).toBeLessThan(lines.findIndex((s) => /^\s*(mount|mkdir|disk|exportfs|systemctl|printf|cat|sed|echo) /.test(s)))
  // the machine's own disk is an overlay, which NFS cannot export: each disk is a tmpfs of its own,
  // so each export keeps its own options, mounted once however often it runs
  expect(lines).toContain('  mountpoint -q "$1" || mount -t tmpfs -o "size=$2,mode=$3" "$4" "$1"')
  for (const d of ["disk /srv/nfs ", "disk /srv/nfs/projects ", "disk /srv/nfs/public "]) expect(lines.some((s) => s.startsWith(d))).toBe(true)
  // the server the client lessons mount from: the NFSv4 root, and mountd and statd on fixed ports
  expect(lines).toContain("/srv/nfs 10.200.0.0/16(ro,fsid=0,no_subtree_check)")
  expect(lines).toContain("port=20048")
  expect(lines).toContain("systemctl restart nfs-server")
})

it("gives the email module's lab machines the lab's DNS, and a Postfix for their own domain, with mail-lab, which refuses to run anywhere but in a machine systemd boots", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const lab = l.addons.find((la) => la.addon.name === "linux-services")?.files.find((f) => f.name === "usr/local/lib/lab/mail-lab")
  expect(lab?.mode).toBe(0o755)
  const text = new TextDecoder().decode(lab?.content)
  const lines = text.split("\n")
  // in the node it would write a unit into the node's own /etc and point the node's resolv.conf at it
  const guard = lines.findIndex((s) => s.startsWith('[ "$(cat /proc/1/comm 2>/dev/null)" = systemd ] ||'))
  expect(guard).toBeGreaterThan(-1)
  expect(guard).toBeLessThan(lines.findIndex((s) => /^\s*(cat|cp|printf|postconf|newaliases|systemctl|hostname|case) /.test(s)))
  // mail finds a domain's server by its MX record: each machine answers for both domains itself,
  // on an address of its own, and its lookups go there
  expect(lines).toContain("Type=forking")
  for (const s of [
    "--listen-address=127.0.0.2 --bind-interfaces --local=/test/",
    "--mx-host=north.test,mail.north.test,10 --mx-host=south.test,mail.south.test,10",
    "--host-record=mail.north.test,10.200.1.2 --host-record=mail.south.test,10.200.2.2",
    // a domain with no machine of its own, whose mail lab1 takes: Postfix's virtual alias domain
    "--mx-host=west.test,mail.north.test,10",
  ])
    expect(text).toContain(s)
  expect(lines).toContain("nameserver 127.0.0.2")
  // with sss in nsswitch.conf and no SSSD running, a missing user is a failed lookup, and Postfix's
  // local defers mail for one for five days instead of bouncing it: users come from the files alone
  expect(lines).toContain("sed -i -E '/^(passwd|group|shadow):/s/ sss//' /etc/nsswitch.conf")
  // the Postfix the lessons after the first start from: Ubuntu's own main.cf for the machine's
  // domain, logged to /var/log/mail.log by rsyslog, as on a stock Ubuntu
  expect(lines).toContain("cp /usr/share/postfix/main.cf.debian /etc/postfix/main.cf")
  expect(lines).toContain("systemctl enable -q --now rsyslog")
  // and the Dovecot the delivery lesson sets up: Maildir in each home, delivered by LMTP with Sieve,
  // on a socket in Postfix's chroot that Postfix's local hands each user's mail to
  expect(lines).toContain("mail_inbox_path = ~/Maildir")
  expect(lines).toContain("  unix_listener /var/spool/postfix/private/dovecot-lmtp {")
  expect(lines).toContain("postconf -e 'mailbox_transport = lmtp:unix:private/dovecot-lmtp'")
})

it("gives the directory module's lab machines lab1's name, and lab1 a directory of users and groups and StartTLS, with ldap-lab, which refuses to run anywhere but in a machine systemd boots", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const services = l.addons.find((la) => la.addon.name === "linux-services")
  const lab = services?.files.find((f) => f.name === "usr/local/lib/lab/ldap-lab")
  expect(lab?.mode).toBe(0o755)
  expect(services?.addon.description).toContain("ldap-lab")
  const text = new TextDecoder().decode(lab?.content)
  const lines = text.split("\n")
  // in the node it would start a slapd and write the node's own /etc/hosts
  const guard = lines.findIndex((s) => s.startsWith('[ "$(cat /proc/1/comm 2>/dev/null)" = systemd ] ||'))
  expect(guard).toBeGreaterThan(-1)
  expect(guard).toBeLessThan(lines.findIndex((s) => /^\s*(cat|cp|printf|grep|ldapadd|ldapmodify|systemctl|hostname|case|ext) /.test(s)))
  // both machines find lab1 by the name its certificate has
  expect(lines).toContain("grep -q ' ldap.lab.test' /etc/hosts || echo '10.200.1.2 ldap.lab.test ldap' >>/etc/hosts")
  // root's ldapi:/// connection changes cn=config and only reads the directory, whose own rules come
  // first, so the admin writes the tree, and only once
  expect(lines).toContain('ext() { "$@" -Q -Y EXTERNAL -H ldapi:///; }')
  expect(lines).toContain("if ! ext ldapsearch -s base -b ou=people,dc=lab,dc=test >/dev/null 2>&1; then")
  expect(lines).toContain("  } | ldapadd -x -D cn=admin,dc=lab,dc=test -w secret -H ldapi:/// >/dev/null")
  // the users SSSD gives the machines: POSIX accounts, with hashed passwords
  for (const s of ["objectClass: posixAccount", "objectClass: shadowAccount", 'userPassword: $(slappasswd -s "$5")']) expect(lines).toContain(s)
  for (const s of ["user kim 10001 'Kim Lee' Lee Kim-dir-26", "user alex 10002 'Alex Moss' Moss Alex-dir-26", "user sam 10003 'Sam Reyes' Reyes Sam-dir-26"])
    expect(text).toContain(s)
  // two kinds of group: posixGroup for the machines' groups, groupOfNames with DNs for slapd's own rules
  expect(text).toContain("'dn: cn=team,ou=groups,dc=lab,dc=test' 'objectClass: posixGroup' 'cn: team' 'gidNumber: 10000'")
  expect(text).toContain("'dn: cn=helpdesk,ou=groups,dc=lab,dc=test' 'objectClass: groupOfNames'")
  // tls: a key slapd can read once it runs as openldap, and the CA every client on lab1 trusts
  expect(lines).toContain("chgrp openldap /etc/ssl/lab/ldap.lab.test.key")
  expect(lines).toContain("olcTLSCertificateFile: /etc/ssl/lab/ldap.lab.test.chain.crt")
  expect(lines).toContain("olcTLSCertificateKeyFile: /etc/ssl/lab/ldap.lab.test.key")
  expect(lines).toContain("grep -q '^TLS_CACERT' /etc/ldap/ldap.conf || echo 'TLS_CACERT /srv/ca/root/ca.crt' >>/etc/ldap/ldap.conf")
})

it("gives the firewall module's lab machine a LAN, a DMZ and services to protect with fw-lab, which refuses to run anywhere but in a machine systemd boots", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const services = l.addons.find((la) => la.addon.name === "linux-services")
  const lab = services?.files.find((f) => f.name === "usr/local/lib/lab/fw-lab")
  expect(lab?.mode).toBe(0o755)
  expect(services?.addon.description).toContain("fw-lab")
  const lines = new TextDecoder().decode(lab?.content).split("\n")
  // in the node it would make bridges and namespaces in the node's own network and route between them
  const guard = lines.findIndex((s) => s.startsWith('[ "$(cat /proc/1/comm 2>/dev/null)" = systemd ] ||'))
  expect(guard).toBeGreaterThan(-1)
  expect(guard).toBeLessThan(lines.findIndex((s) => /^\s*(ip|rm|systemctl|systemd-run|sysctl|printf|cat|bridge|host) /.test(s)))
  // the LAN the machine guards, with IPv6 beside IPv4 so a firewall for one family alone shows its hole,
  // and a DMZ it routes to
  for (const s of [
    "bridge lan0 192.168.10.1 fd00:10::1",
    "bridge dmz0 172.16.0.1 fd00:16::1",
    "host pc1 lan0 192.168.10.11 fd00:10::11",
    "host pc2 lan0 192.168.10.12 fd00:10::12",
    "host web dmz0 172.16.0.10 fd00:16::10",
  ])
    expect(lines).toContain(s)
  expect(lines).toContain("sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1")
  // the node's br_netfilter would pass what the bridges switch, pc1 to pc2, through the IP hooks as
  // if lab1 routed it; the switches are the machine's own network namespace's, as a router's are.
  // A kernel without the module has no switches, and set -e would end the script at a sysctl of them
  const trimmed = lines.map((s) => s.trim())
  const off = trimmed.indexOf("sysctl -qw net.bridge.bridge-nf-call-iptables=0 net.bridge.bridge-nf-call-ip6tables=0 net.bridge.bridge-nf-call-arptables=0")
  expect(off).toBeGreaterThan(0)
  expect(trimmed[off - 1]).toBe("if [ -d /proc/sys/net/bridge ]; then")
  // the services a ruleset lets in or keeps out: sshd, a web server open to all and an admin page for pc1 alone
  expect(lines).toContain("systemctl start ssh")
  expect(lines.some((s) => s.includes("--unit=fw-http") && s.includes("/usr/local/lib/lab/backend lab1 80"))).toBe(true)
  expect(lines.some((s) => s.includes("--unit=fw-admin") && s.includes("/usr/local/lib/lab/backend admin 8080"))).toBe(true)
  // and a web server in the DMZ, in its namespace, as a unit a lesson can stop and start again
  expect(
    lines.some((s) => s.includes("--unit=fw-web") && s.includes("NetworkNamespacePath=/run/netns/web") && s.includes("/usr/local/lib/lab/backend web 80")),
  ).toBe(true)
  // it adds no rules of its own: the ruleset is the lesson's
  expect(lines.some((s) => /^\s*(nft|iptables|ufw|firewall-cmd) /.test(s))).toBe(false)
})

it("gives the NAT module's lab machine a LAN, the internet and a DMZ to route between with nat-lab, which refuses to run anywhere but in a machine systemd boots", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const services = l.addons.find((la) => la.addon.name === "linux-services")
  const lab = services?.files.find((f) => f.name === "usr/local/lib/lab/nat-lab")
  expect(lab?.mode).toBe(0o755)
  expect(services?.addon.description).toContain("nat-lab")
  const text = new TextDecoder().decode(lab?.content)
  const lines = text.split("\n")
  const trimmed = lines.map((s) => s.trim())
  // in the node it would make bridges and namespaces in the node's own network and route between them
  const guard = lines.findIndex((s) => s.startsWith('[ "$(cat /proc/1/comm 2>/dev/null)" = systemd ] ||'))
  expect(guard).toBeGreaterThan(-1)
  expect(guard).toBeLessThan(lines.findIndex((s) => /^\s*(ip|rm|systemctl|systemd-run|sysctl|printf|cat|bridge|host|static) /.test(s)))
  // the router's three networks: the LAN, with IPv6 a global prefix the router routes, the internet,
  // where the router has its one public address, and a DMZ of web servers to balance
  for (const s of [
    "bridge lan0 192.168.10.1 2001:db8:10::1",
    "bridge wan0 198.51.100.2 2001:db8:100::2",
    "bridge dmz0 172.16.0.1",
    "host pc1 lan0 enp1s0 52:54:00:00:10:01",
    "host pc2 lan0 enp2s0 52:54:00:00:10:02",
    "host outside wan0 eth0 52:54:00:00:64:0a",
    "host web1 dmz0 eth0 52:54:00:00:16:0b",
    "host web2 dmz0 eth0 52:54:00:00:16:0c",
    "static web1 eth0 172.16.0.11",
    "static web2 eth0 172.16.0.12",
  ])
    expect(trimmed).toContain(s)
  // outside is on the internet: no route to the private LAN, which only NAT reaches it from, and
  // one to the LAN's IPv6 prefix through the router, as the ISP that gave the prefix routes it
  expect(trimmed).toContain("ip -n outside -6 route add 2001:db8:10::/64 via 2001:db8:100::2")
  expect(text).not.toMatch(/ip -n outside (-4 )?route add (default|192\.168)/)
  // without router the PCs have their addresses and the machine forwards; with it they wait for a
  // DHCP server, and forwarding is what the machine's own settings make it
  const branch = text.slice(text.indexOf('\nif [ "$what" = nat ]; then\n'))
  const nat = branch.slice(0, branch.indexOf("\nelse\n"))
  expect(nat).toContain("static pc1 enp1s0 192.168.10.11 2001:db8:10::11")
  expect(nat).toContain("static pc2 enp2s0 192.168.10.12 2001:db8:10::12")
  expect(nat).toContain("sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1")
  expect(text.split("net.ipv4.ip_forward=1").length).toBe(2)
  // the machine's network copies IPv4 forwarding, on, from the node's kernel: with router it gets
  // the kernel's default at every boot, a file systemd-sysctl reads before /etc/sysctl.d, and has
  // every file's forwarding line applied now as a boot does, so a reboot shows what the machine's
  // own settings do. Only that key: the rest would warn of the node kernel's missing switches
  const router = branch.slice(branch.indexOf("\nelse\n"), branch.indexOf("\nfi\n") + 1)
  const vendor = router.indexOf("/usr/lib/sysctl.d/10-nat-lab.conf")
  expect(vendor).toBeGreaterThan(-1)
  expect(router).toContain("'net.ipv4.ip_forward = 0'")
  expect(router.indexOf("/usr/lib/systemd/systemd-sysctl --prefix=net.ipv4.ip_forward\n")).toBeGreaterThan(vendor)
  // the bridges switch, as fw-lab's do, with the node's br_netfilter off for them where it is loaded
  const off = trimmed.indexOf("sysctl -qw net.bridge.bridge-nf-call-iptables=0 net.bridge.bridge-nf-call-ip6tables=0 net.bridge.bridge-nf-call-arptables=0")
  expect(off).toBeGreaterThan(0)
  expect(trimmed[off - 1]).toBe("if [ -d /proc/sys/net/bridge ]; then")
  // the servers, each a unit in its namespace: outside's web server and DNS server, pc2's web server
  // for a port forward, and the DMZ's two
  for (const [unit, ns, cmd] of [
    ["nat-outside", "outside", "/usr/local/lib/lab/backend outside 80"],
    ["nat-dns", "outside", "/usr/sbin/dnsmasq"],
    ["nat-pc2", "pc2", "/usr/local/lib/lab/backend pc2 80"],
    ["nat-web1", "web1", "/usr/local/lib/lab/backend web1 80"],
    ["nat-web2", "web2", "/usr/local/lib/lab/backend web2 80"],
  ])
    expect(lines.some((s) => s.includes(`--unit=${unit}`) && s.includes(`NetworkNamespacePath=/run/netns/${ns}`) && s.includes(cmd))).toBe(true)
  // it adds no rules and no virtual servers: translating and balancing are the lessons'
  expect(lines.some((s) => /^\s*(nft|iptables|ip6tables|ipvsadm) /.test(s))).toBe(false)
})

it("gives the SSH module's lab machines an sshd, accounts with passwords and no penalties for each other, and lab2 inner behind it, with ssh-lab, which refuses to run anywhere but in a machine systemd boots", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const labAddon = l.addons.find((la) => la.addon.name === "linux-lab")
  const lab = labAddon?.files.find((f) => f.name === "usr/local/lib/lab/ssh-lab")
  expect(lab?.mode).toBe(0o755)
  expect(labAddon?.addon.description).toContain("ssh-lab")
  const text = new TextDecoder().decode(lab?.content)
  const lines = text.split("\n")
  // in the node it would start the node's own sshd and set the node's passwords
  const guard = lines.findIndex((s) => s.startsWith('[ "$(cat /proc/1/comm 2>/dev/null)" = systemd ] ||'))
  expect(guard).toBeGreaterThan(-1)
  expect(guard).toBeLessThan(lines.findIndex((s) => /^\s*(printf|systemctl|useradd|chpasswd|ip|grep|case) /.test(s)))
  // the lessons and checks fail logins on purpose: PerSourcePenalties would then turn lab1 away
  expect(text).toContain("'PerSourcePenaltyExemptList 127.0.0.0/8,::1,10.200.0.0/16,10.201.0.1'")
  // a password only while an account has none, so one a learner set stays
  expect(lines).toContain("for a in learner:Lab-ssh-26 kim:Kim-ssh-26 alex:Alex-ssh-26; do")
  expect(lines).toContain("    '!' | '!*' | '*' | '') echo \"$a\" | chpasswd ;;")
  // inner: a namespace on lab2 with an sshd of its own, in a unit that outlives the setup
  expect(lines).toContain("  ip -n inner addr add 10.201.0.2/24 dev eth0")
  expect(text).toContain("systemd-run -q --unit=sshd-inner")
  expect(text).toContain("-o HostKey=/etc/ssh/inner/ssh_host_ed25519_key")
})

it("installs xauth and the X clients for the port forwarding lesson's ssh -X, and no X server", () => {
  const x11 = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons.find((a) => a.addon.name === "linux-x11")
  const words = (script = "") => script.split(/\s+/)
  for (const p of ["xauth", "x11-apps"]) {
    expect(words(x11?.addon.install)).toContain(p)
    expect(words(x11?.addon.remove)).toContain(p)
  }
  for (const p of ["xserver-xorg", "xvfb", "xserver-xorg-core"]) expect(words(x11?.addon.install)).not.toContain(p)
  // sshd turns -X down without xauth
  expect(x11?.addon.ready?.run).toContain("command -v xauth")
})

it("keeps what systemd's install changes in one copy that linux-lab, linux-net, linux-services and Docker's tools share, taken by whichever brings systemd and put back by whichever takes it off", () => {
  const addons = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons
  const block = (script: string) => {
    const at = script.indexOf("y=/var/lib/sandbox/systemd\n")
    return at < 0 ? "" : script.slice(at, script.indexOf("\nfi\n", at) + 4)
  }
  const [lab, net, tools, services] = ["linux-lab", "linux-net", "docker-tools", "linux-services"].map((n) => addons.find((a) => a.addon.name === n)?.addon)
  const [save, restore] = [block(lab?.install ?? ""), block(lab?.remove ?? "")]
  // taken only while systemd is not on yet, and put back only once it is gone
  expect(save).toContain(`if [ ! -d $y ] && [ "$(dpkg-query -W -f='\${db:Status-Status}' systemd 2>/dev/null)" != installed ]; then`)
  expect(save).toContain("tar -C / -cpf $y/changed.tar -T -")
  expect(restore).toContain(`if [ -d $y ] && [ "$(dpkg-query -W -f='\${db:Status-Status}' systemd 2>/dev/null)" != installed ]; then`)
  expect(restore).toContain("tar -C / -xpf $y/changed.tar")
  expect(restore).toContain("rm -rf $y")
  // the same in all four: a copy of its own, taken after another add-on's systemd, put back that
  // systemd's changes, and one discarded while another kept systemd on was lost. Docker's tools
  // bring systemd with tcpdump and the OpenSSH server, linux-services with nearly every server
  for (const a of [net, tools, services]) {
    expect(block(a?.install ?? "")).toBe(save)
    expect(block(a?.remove ?? "")).toBe(restore)
  }
  expect(lab?.install).not.toContain("$s/changed")
  // the copy comes before the packages, and goes back after them
  for (const a of [lab, net, tools, services]) {
    expect(a?.install.indexOf(save)).toBeLessThan(a?.install.indexOf("packages install ") ?? -1)
    expect(a?.remove.indexOf(restore)).toBeGreaterThan(a?.remove.indexOf("packages remove ") ?? -1)
  }
})

it("deletes the accounts linux-lab, linux-net, linux-services, linux-system and Docker's tools made in one way, and hands one still in use to the others on, for the last of them to delete", () => {
  const addons = get(loadProfiles(findRoot(import.meta.dir)), "linux").addons
  const block = (n: string) => {
    const remove = addons.find((a) => a.addon.name === n)?.addon.remove ?? ""
    const at = remove.indexOf("  used=$({\n")
    return at < 0 ? "" : remove.slice(at, remove.indexOf("  rm -rf $s\n", at))
  }
  const [lab, net, services, system, tools] = ["linux-lab", "linux-net", "linux-services", "linux-system", "docker-tools"].map(block)
  expect(lab).not.toBe("")
  // the same in all five: each comes off while the others may keep what it made in use
  expect([net === lab, services === lab, system === lab, tools === lab]).toEqual([true, true, true, true])
  // an account a package still on declares for systemd-sysusers stays, as systemd's and D-Bus's do
  // while the other of linux-lab and linux-net keeps them
  expect(lab).toContain(`awk '$1 ~ /^u/ { print "u " $2; print "g " $2 } $1 == "g" { print "g " $2 }' /usr/lib/sysusers.d/*.conf 2>/dev/null`)
  // and the group an account that stays has for its own: FRR gives /var/log/frr to the syslog
  // account rsyslog made, and groupdel refused syslog's group, which stopped linux-lab's remove
  const own = lab.indexOf(`used=$(echo "$used"; awk -F: 'NR == FNR { g[$3] = $1; next } { print "g " g[$4] }' /etc/group /etc/passwd)`)
  expect([own > lab.indexOf('userdel "$u"'), own < lab.indexOf('groupdel "$g"')]).toEqual([true, true])
  // the ones that stay go to the lists of the other add-ons on that keep them, which delete them
  // once nothing uses them: linux-net's systemd accounts were left when linux-lab kept them in use
  for (const [list, db] of [
    ["users", "passwd"],
    ["groups", "group"],
  ]) {
    const pass = lab.indexOf(`for o in /var/lib/sandbox/*/${list}; do`)
    expect(`${list} ${pass > lab.indexOf('groupdel "$g"')}`).toBe(`${list} true`)
    expect(lab.slice(pass)).toContain(`if [ "$o" != $s/${list} ] && [ -f "$o" ]; then`)
    expect(lab.slice(pass)).toContain(`if getent ${db} "$a" >/dev/null; then echo "$a"; fi; done >>"$o"`)
  }
})

/** a folder of commands that log how they were called to $LOG, and print what `out` gives them */
function stubs(out: Record<string, string> = {}) {
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "sy-bin-"))
  for (const name of ["apt-get", "apt-mark", "dpkg-query"])
    fs.writeFileSync(path.join(bin, name), `#!/bin/sh\necho "${name} $*" >>"$LOG"\n${out[name] ?? ""}\n`, { mode: 0o755 })
  return bin
}

it("keeps an add-on's package lists in its cache with its packages, and takes off what only it pulled in by the archive's priorities", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const helper = path.join(l.dir, l.profile.files ?? "", "usr/local/lib/sandbox/packages")
  const bin = stubs({ "dpkg-query": "printf 'docker-ce installed\\nnever-there not-installed\\n'" })
  const cache = fs.mkdtempSync(path.join(os.tmpdir(), "sy-cache-"))
  try {
    const log = path.join(cache, "log")
    const env = { PATH: `${bin}:${process.env.PATH}`, SANDBOX_CACHE: cache, LOG: log }
    for (const args of [
      ["install", "docker-ce"],
      ["remove", "docker-ce", "never-there"],
    ]) {
      const r = Bun.spawnSync(["sh", helper, ...args], { env, stdout: "pipe", stderr: "pipe" })
      expect(`${args[0]} ${r.exitCode} ${r.stderr.toString().trim()}`.trim()).toBe(`${args[0]} 0`)
    }
    // the lists stay in the cache, as the packages do, so the next time fetches only what changed
    // since; dpkg keeps the priority each package's own control file gave it, which can say
    // required where the archive says important, and apt never autoremoves a required package,
    // so a remove goes by the archive's, from lists fetched first
    const apt = `apt-get -o Dir::Cache::archives=${cache}/apt/ -o Dir::State::Lists=${cache}/lists/`
    expect(
      fs
        .readFileSync(log, "utf8")
        .split("\n")
        .filter((x) => /^apt-(get|mark) /.test(x)),
    ).toEqual([
      `${apt} update -q`,
      `${apt} install -y -q --no-install-recommends docker-ce`,
      `${apt} autoclean -q`,
      `${apt} update -q`,
      "apt-mark unhold docker-ce",
      `${apt} purge -y -q --allow-change-held-packages docker-ce`,
      `${apt} -o APT::AutoRemove::RecommendsImportant=false autoremove -y -q --purge`,
      // adduser was not pulled in, so it stays (packages-overlap.test.ts has the purge)
      "apt-mark showauto adduser",
    ])
    for (const d of ["apt/partial", "lists/partial"]) expect(fs.existsSync(path.join(cache, d))).toBe(true)
  } finally {
    fs.rmSync(bin, { recursive: true, force: true })
    fs.rmSync(cache, { recursive: true, force: true })
  }
})

it("builds the linux base in four stages: every package in the first, with apt's lists in the build cache, then VS Code, then the shell, then the rest", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const [system, editor, shell, tidy, ...more] = stagesOf(l)
  expect([system?.name, editor?.name, shell?.name, tidy?.name, more.length]).toEqual(["system", "editor", "shell", "tidy", 0])
  // a change to a setting or a command builds the last stage alone, the shell's files the last
  // two, and a new VS Code the last three
  expect(system.files.map((f) => f.name)).toEqual(["usr/local/lib/sandbox/minimized"])
  expect(editor.files.map((f) => f.name)).toEqual(["usr/local/lib/sandbox/get", "usr/local/lib/sandbox/vsix"])
  expect(shell.files.map((f) => f.name)).toEqual([
    "home/learner/.oh-my-zsh/custom/themes/switchyard.zsh-theme",
    "home/learner/.zprofile",
    "home/learner/.zshenv",
    "home/learner/.zshrc",
    "root/.zprofile",
    "root/.zshrc",
  ])
  expect(tidy.files.map((f) => f.name)).toContain("usr/local/share/sandbox/vscode/linux.json")
  for (const s of [editor, shell, tidy]) expect(`${s.name}: ${/\bapt-get\b|^\s*apt /m.test(s.script)}`).toBe(`${s.name}: false`)
  // apt's package lists and packages go to the build cache while the stage runs, and never into
  // the image: a build fetches only the lists that changed
  const run = system.script
  expect(run).toContain(`Dir::Cache::archives "%s/apt/";\\nDir::State::Lists "%s/lists/";`)
  expect(run.indexOf(">/etc/apt/apt.conf.d/99-sandbox-cache")).toBeLessThan(run.indexOf("apt-get update"))
  expect(run.lastIndexOf("rm -f /etc/apt/apt.conf.d/99-sandbox-cache")).toBeGreaterThan(run.lastIndexOf("apt-get"))
  expect(prepareScript(l.profile)).not.toContain("/var/lib/apt/lists")
})

it("makes the linux base a full Ubuntu, not the minimized one its image is: every package's manuals, documentation and translations, and man", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const run = stagesOf(l)[0].script
  const at = (text: string) => {
    expect(run).toContain(text)
    return run.indexOf(text)
  }
  // dpkg leaves nothing out of the packages installed after it, the image's own get theirs back
  // once GNU coreutils has replaced the Rust ones, and man is man-db's in place of the stub that
  // says the system was minimized
  expect(at("rm -f /etc/dpkg/dpkg.cfg.d/excludes")).toBeLessThan(at('echo "Installing the everyday tools"'))
  // the Rust coreutils go whole, the binaries with the package that put them in place, so none
  // are installed again for their manuals
  expect(at("coreutils-from-gnu coreutils-from-uutils- rust-coreutils-\n")).toBeLessThan(
    at("minimized | xargs -r apt-get install -y -q --no-install-recommends --reinstall"),
  )
  expect(at("dpkg-divert --quiet --remove --rename /usr/bin/man")).toBeLessThan(at(" man-db manpages "))
})

it("names the packages a minimized Ubuntu left without their manuals, documentation or translations, once each, as dpkg records them", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const helper = path.join(l.dir, l.profile.files ?? "", "usr/local/lib/sandbox/minimized")
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "sy-bin-"))
  // dpkg's own lines: a conffile and a changed file are not missing ones, and some files are named
  // with ": " in them, as Perl's manuals are with "::", or with spaces
  const dpkg = `#!/bin/sh
case "$1" in
--verify) cat <<'EOT'
missing     /usr/share/doc/libgnutls30t64/NEWS.gz
missing     /usr/share/doc/libgnutls30t64/AUTHORS.gz
missing   c /etc/default/useradd
??5??????   /usr/share/doc/bash/README
missing     /usr/share/man/man3/Text::CharWidth.3pm.gz
missing     /usr/share/locale/de/LC_MESSAGES/tar.mo
missing     /usr/lib/os-release
missing     /usr/share/doc/two packages/read me
EOT
  ;;
-S)
  shift
  for f; do
    case $f in
    */libgnutls30t64/*) echo "libgnutls30t64:arm64: $f" ;;
    */Text::*) echo "libtext-charwidth-perl: $f" ;;
    */tar.mo) echo "tar: $f" ;;
    "/usr/share/doc/two packages/read me") echo "diversion by other from: $f"; echo "first, second:arm64: $f" ;;
    *) echo "dpkg-query: no path found matching pattern $f" >&2; status=1 ;;
    esac
  done
  exit \${status:-0} ;;
esac
`
  try {
    fs.writeFileSync(path.join(bin, "dpkg"), dpkg, { mode: 0o755 })
    const r = Bun.spawnSync(["sh", helper], { env: { PATH: `${bin}:${process.env.PATH}` }, stdout: "pipe", stderr: "pipe" })
    expect(`${r.exitCode} ${r.stderr.toString().trim()}`.trim()).toBe("0")
    expect(r.stdout.toString().trim().split("\n").sort()).toEqual(["first", "libgnutls30t64:arm64", "libtext-charwidth-perl", "second:arm64", "tar"])
  } finally {
    fs.rmSync(bin, { recursive: true, force: true })
  }
})
