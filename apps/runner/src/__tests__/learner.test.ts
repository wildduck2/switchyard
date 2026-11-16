import { expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { findRoot } from "@switchyard/kit/fs"
import type { Profile } from "@switchyard/kit/profile"

import { loadProfiles } from "../profiles"

const linux = () => {
  const lp = loadProfiles(findRoot(import.meta.dir)).get("linux")
  if (!lp) throw new Error("the linux profile is missing")
  return lp
}
/** the profile's prepare as one script: its stages' scripts, in order */
const prepareScript = (p: Profile) => (typeof p.prepare === "string" ? p.prepare : p.prepare.map((s) => s.run).join("\n"))
const text = (name: string) => new TextDecoder().decode(linux().files.find((f) => f.name === name)?.content ?? new Uint8Array())
const fileAt = (name: string) => path.join(linux().dir, linux().profile.files ?? "", name)

it("works as the learner, in their lab", () => {
  expect(linux().profile.user).toBe("learner")
  expect(linux().profile.workdir).toBe("/home/learner/lab")
})

it("makes the learner, with a sudo that asks no password, and the docker group before Docker comes", () => {
  const s = prepareScript(linux().profile)
  expect(s).toContain(" manpages sudo ")
  expect(s).toContain("groupadd --system docker")
  expect(s).toContain("useradd --create-home --uid 1000 --shell /usr/bin/zsh --groups sudo,docker learner")
  expect(s).toContain("printf 'learner ALL=(ALL:ALL) NOPASSWD: ALL\\n' >/etc/sudoers.d/learner")
  expect(s).toContain("chmod 440 /etc/sudoers.d/learner")
  expect(s).toContain("install -d -o learner -g learner /home/learner/lab")
})

it("leaves no trace of root's lab in the base", () => {
  const l = linux()
  for (const f of l.files) expect(`${f.name} ${new TextDecoder().decode(f.content).includes("/root/lab")}`).toBe(`${f.name} false`)
  expect(prepareScript(l.profile)).not.toContain("/root/lab")
})

it("prompts as Ubuntu does, with whoever is at it", () => {
  const r = Bun.spawnSync(["bash", "-c", '. "$1"; printf %s "$PS1"', "bash", fileAt("etc/profile.d/switchyard.sh")], {
    env: { PATH: "/usr/bin:/bin", SWITCHYARD_MOTD: "1" },
  })
  expect(r.stdout.toString()).toBe("\\[\\e[01;32m\\]\\u@\\h\\[\\e[00m\\]:\\[\\e[01;34m\\]\\w\\[\\e[00m\\]\\$ ")
})

it("keeps bash's prompt in bash, so a shell started from it draws its own", () => {
  // sh reads PS1 from the environment too, and would print bash's \u@\h escapes as they are
  const r = Bun.spawnSync(["bash", "-c", '. "$1"; /usr/bin/env | /usr/bin/grep "^PS1=" || echo none', "bash", fileAt("etc/profile.d/switchyard.sh")], {
    env: { PATH: "/usr/bin:/bin", SWITCHYARD_MOTD: "1" },
  })
  expect(r.stdout.toString()).toBe("none\n")
})

/** zsh, the Mac's, with the file sourced the way a login sources it, then `cmd` */
const zsh = (file: string, cmd: string, env: Record<string, string> = {}) =>
  Bun.spawnSync(["/bin/zsh", "-f", "-c", `source "$1"; ${cmd}`, "zsh", file], { env: { PATH: "/usr/bin:/bin", ...env }, stderr: "pipe" })

it("opens the terminal in zsh, the learner's and root's login shell", () => {
  const p = linux().profile
  const s = prepareScript(p)
  expect(p.shell).toEqual(["zsh", "-l"])
  expect(s).toMatch(/ manpages sudo zsh /)
  expect(s).toContain("chsh -s /usr/bin/zsh root")
  for (const name of ["home/learner/.zshenv", "home/learner/.zprofile", "home/learner/.zshrc", "root/.zprofile", "root/.zshrc"]) {
    const r = Bun.spawnSync(["/bin/zsh", "-n", fileAt(name)], { stderr: "pipe" })
    expect(`${name} ${r.exitCode} ${r.stderr.toString()}`).toBe(`${name} 0 `)
  }
})

it("runs /etc/profile on a zsh login, as bash does, for the PATH the add-ons set and the line the terminal opens on", () => {
  for (const name of ["home/learner/.zprofile", "root/.zprofile"]) expect(text(name)).toContain("emulate sh -c '. /etc/profile'\n")
  // Ubuntu's /etc/zsh/zshrc sets up completion, which Oh My Zsh does itself
  expect(text("home/learner/.zshenv")).toContain("skip_global_compinit=1\n")
})

it("prompts root, after sudo -i, as Ubuntu prompts it, without Oh My Zsh", () => {
  const r = zsh(fileAt("root/.zshrc"), 'print -r -- "$PROMPT"; [[ -o nomatch ]] || print nomatch-off')
  expect(`${r.stdout}${r.stderr}`).toBe("%B%F{green}%n@%m%f%b:%B%F{blue}%~%f%b%# \nnomatch-off\n")
  expect(text("root/.zshrc")).not.toContain("oh-my-zsh")
})

it("opens VS Code's terminal in zsh as well, where Oh My Zsh's rust plugin completes Rust's commands", () => {
  const settings = JSON.parse(text("usr/local/share/sandbox/vscode/linux.json"))
  expect(settings["terminal.integrated.defaultProfile.linux"]).toBe("zsh")
  expect(settings["terminal.integrated.profiles.linux"]).toEqual({ zsh: { path: "/usr/bin/zsh", args: ["-l"] } })
  const rust = linux().addons.find((a) => a.addon.name === "rust")?.addon
  expect(`${rust?.install}${rust?.remove}`).not.toContain("vendor-completions")
})

// these tests run as a user, never root: as root the script would go on to control a daemon
it.skipIf(process.getuid?.() === 0)("tells the learner to use sudo to control Docker's daemon", () => {
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "sy-dockerd-"))
  try {
    fs.writeFileSync(path.join(bin, "dockerd"), "#!/bin/sh\n", { mode: 0o755 })
    for (const cmd of ["restart", "stop", "start", "reload", "config-reset", "supervise"]) {
      const r = Bun.spawnSync(["/bin/sh", fileAt("usr/local/bin/sandbox-dockerd"), cmd], { env: { PATH: `${bin}:/usr/bin:/bin` }, stderr: "pipe" })
      expect(`${r.exitCode} ${r.stderr.toString().trim()}`).toBe(`1 sandbox-dockerd ${cmd} needs root: sudo sandbox-dockerd ${cmd}`)
    }
  } finally {
    fs.rmSync(bin, { recursive: true, force: true })
  }
})

it("runs VS Code's extension CLI as the learner, and leaves its list theirs", () => {
  const vsix = text("usr/local/lib/sandbox/vsix")
  expect(vsix).toContain("runuser -u learner -- /opt/openvscode-server/bin/openvscode-server --extensions-dir /opt/vscode-extensions")
  expect(vsix).toContain('mv "$l.new" "$l" && chown learner: "$l"')
  expect(prepareScript(linux().profile)).toContain("install -d -o learner -g learner /opt/vscode-extensions")
})

it("starts VS Code's server with the token and the machine's settings the learner's", () => {
  const editor = text("usr/local/bin/sandbox-editor")
  expect(editor).toContain('chown learner: "$TOKEN"')
  expect(editor).toContain("runuser -u learner -- sh -c 'm=$HOME/.openvscode-server/data/Machine")
})

it("empties the learner's lab on a reset, and gives it back to them", () => {
  const reset = text("usr/local/bin/sandbox-reset")
  expect(reset).toContain("find /home/learner/lab /tmp -mindepth 1 -delete")
  expect(reset).toContain("install -d -o learner -g learner /home/learner/lab")
})

it("spares the shell and timeout the runner starts a reset with, so the exec ends only when the reset has", () => {
  const sweep = text("usr/local/bin/sandbox-reset").match(/awk -v ep="\$\{ep:-0\}" -v self="\$\$" '([\s\S]*?)'/)?.[1]
  expect(sweep).toBeDefined()
  // pid ppid: init, the entrypoint (7) and its editor, a lesson's daemon, the reset's exec
  // (timeout, sh -c, the script, its ps), and a terminal with a command running in it
  const ps = "1 0\n7 1\n48 7\n200 1\n100 0\n101 100\n102 101\n103 102\n300 0\n301 300\n"
  const r = Bun.spawnSync(["awk", "-v", "ep=7", "-v", "self=102", sweep ?? ""], { stdin: new TextEncoder().encode(ps) })
  expect(r.stdout.toString().split("\n").filter(Boolean).sort()).toEqual(["200", "301"])
})

it("gives daemon.json back to root on a reset, since a copy moved over it with sudo mv stays the learner's", () => {
  const docker = linux().addons.find((a) => a.addon.name === "docker")?.addon
  expect(docker?.reset).toContain("chown root:root /etc/docker/daemon.json")
})

it("takes the startup files a shell lesson adds away on a reset, since bash -l reads ~/.bash_profile before ~/.profile", () => {
  const shell = linux().addons.find((a) => a.addon.name === "linux-shell")?.addon
  for (const f of [".bash_profile", ".bash_login", ".bash_aliases"]) expect(shell?.reset?.split(/\s+/)).toContain(f)
})

it("installs patch for the comparing lesson and takes it off again, since the base no longer has it", () => {
  const shell = linux().addons.find((a) => a.addon.name === "linux-shell")?.addon
  for (const step of [shell?.install, shell?.remove]) expect(step?.match(/^\s*packages (install|remove) .*$/m)?.[0].split(/\s+/)).toContain("patch")
})

it("takes a lesson's own completions away on a reset, since they sit on the ~/.local/share volume", () => {
  const shell = linux().addons.find((a) => a.addon.name === "linux-shell")?.addon
  expect(shell?.reset?.split(/\s+/)).toContain(".local/share/bash-completion")
})

it("keeps the learner's ~/.local/share on a volume of its own, where a rootless daemon's overlayfs can mount", () => {
  // overlayfs cannot stack on the node's own overlay root; ~/.local/share/docker is a rootless
  // daemon's data root
  expect(linux().profile.volumes).toContain("/home/learner/.local/share")
  // a new volume copies the folder's owner from the image
  expect(prepareScript(linux().profile)).toContain("install -d -o learner -g learner /home/learner/lab /home/learner/.local /home/learner/.local/share")
})
