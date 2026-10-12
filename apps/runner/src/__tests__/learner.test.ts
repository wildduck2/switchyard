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
  const r = Bun.spawnSync(["/bin/sh", "-c", '. "$1"; printf %s "$PS1"', "sh", fileAt("etc/profile.d/switchyard.sh")], {
    env: { PATH: "/usr/bin:/bin", SWITCHYARD_MOTD: "1" },
  })
  expect(r.stdout.toString()).toBe("\\[\\e[01;32m\\]\\u@\\h\\[\\e[00m\\]:\\[\\e[01;34m\\]\\w\\[\\e[00m\\]\\$ ")
})

/** zsh, the Mac's, with the file sourced the way a login sources it, then `cmd` */
const zsh = (file: string, cmd: string, env: Record<string, string> = {}) =>
  Bun.spawnSync(["/bin/zsh", "-f", "-c", `source "$1"; ${cmd}`, "zsh", file], { env: { PATH: "/usr/bin:/bin", ...env }, stderr: "pipe" })

it("opens the terminal in zsh, the learner's and root's login shell, with Oh My Zsh pinned and kept light", () => {
  const p = linux().profile
  const s = prepareScript(p)
  expect(p.shell).toEqual(["zsh", "-l"])
  expect(s).toMatch(/ manpages sudo zsh /)
  expect(s).toContain("chsh -s /usr/bin/zsh root")
  expect(s).toContain(
    "get https://github.com/ohmyzsh/ohmyzsh/archive/083c339e0622bfc144b66ebf1a2e8dbe7d2ada0d.tar.gz cb7965be44c410d99f734748db512d29c3c618b94dd4390045db7d42679c3ba6",
  )
  // its own scripts, themes and the one plugin the learner's ~/.zshrc loads, not the 300 others
  expect(s).toContain("'*/oh-my-zsh.sh' '*/LICENSE.txt' '*/lib/*' '*/tools/*' '*/themes/*' '*/plugins/git/*'")
  expect(s).toContain("chown learner: /home/learner/.zshenv /home/learner/.zprofile /home/learner/.zshrc")
  for (const name of ["home/learner/.zshenv", "home/learner/.zprofile", "home/learner/.zshrc", "root/.zprofile", "root/.zshrc"]) {
    const r = Bun.spawnSync(["/bin/zsh", "-n", fileAt(name)], { stderr: "pipe" })
    expect(`${name} ${r.exitCode} ${r.stderr.toString()}`).toBe(`${name} 0 `)
  }
})

it("gives the learner Oh My Zsh with one theme and the git plugin, no update checks, and commands that run as in bash", () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), "sy-omz-"))
  try {
    // Oh My Zsh as a stub that says what it was asked for
    fs.mkdirSync(path.join(home, "omz"))
    fs.writeFileSync(
      path.join(home, "omz/oh-my-zsh.sh"),
      "print -r -- \"theme=$ZSH_THEME plugins=$plugins update=$(zstyle -s ':omz:update' mode m; print $m) magic=$DISABLE_MAGIC_FUNCTIONS cache=$ZSH_CACHE_DIR\"\nsetopt nomatch\nunsetopt interactive_comments\n",
    )
    const rc = path.join(home, ".zshrc")
    fs.writeFileSync(rc, text("home/learner/.zshrc").replace("/usr/share/oh-my-zsh", path.join(home, "omz")))
    // a word with * or ? that matches nothing stays as typed, as a URL in a lesson's curl, and # starts a comment
    const r = zsh(rc, "print -r -- curl http://localhost:8080/?q=1 *.nothing; [[ -o interactive_comments ]] && print comments", { HOME: home })
    expect(`${r.stdout}${r.stderr}`).toBe(
      `theme=robbyrussell plugins=git update=disabled magic=true cache=${home}/.cache/oh-my-zsh\ncurl http://localhost:8080/?q=1 *.nothing\ncomments\n`,
    )
    expect(text("home/learner/.zshrc")).toContain("export ZSH=/usr/share/oh-my-zsh\n")
  } finally {
    fs.rmSync(home, { recursive: true, force: true })
  }
})

it("runs /etc/profile on a zsh login, as bash does, for the PATH the add-ons set and the line the terminal opens on", () => {
  for (const name of ["home/learner/.zprofile", "root/.zprofile"]) expect(text(name)).toContain("emulate sh -c '. /etc/profile'\n")
  // Ubuntu's /etc/zsh/zshrc sets up completion, which Oh My Zsh does itself
  expect(text("home/learner/.zshenv")).toContain("skip_global_compinit=1\n")
})

it("prompts root, in the Admin terminal, as Ubuntu prompts it, without Oh My Zsh", () => {
  const r = zsh(fileAt("root/.zshrc"), 'print -r -- "$PROMPT"; [[ -o nomatch ]] || print nomatch-off')
  expect(`${r.stdout}${r.stderr}`).toBe("%B%F{green}%n@%m%f%b:%B%F{blue}%~%f%b%# \nnomatch-off\n")
  expect(text("root/.zshrc")).not.toContain("oh-my-zsh")
})

it("opens VS Code's terminal in zsh as well, and Rust's completions are zsh's too", () => {
  const settings = JSON.parse(text("usr/local/share/sandbox/vscode/linux.json"))
  expect(settings["terminal.integrated.defaultProfile.linux"]).toBe("zsh")
  expect(settings["terminal.integrated.profiles.linux"]).toEqual({ zsh: { path: "/usr/bin/zsh", args: ["-l"] } })
  const rust = linux().addons.find((a) => a.addon.name === "rust")?.addon
  expect(rust?.install).toContain("as_learner rustup completions zsh >/usr/share/zsh/vendor-completions/_rustup")
  expect(rust?.install).toContain("as_learner rustup completions zsh cargo >/usr/share/zsh/vendor-completions/_cargo")
  expect(rust?.remove).toContain("/usr/share/zsh/vendor-completions/_rustup /usr/share/zsh/vendor-completions/_cargo")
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
