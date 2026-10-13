import { expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { findRoot } from "@switchyard/kit/fs"
import type { Profile } from "@switchyard/kit/profile"

import { loadProfiles } from "../profiles"

const profile = (name: string) => {
  const lp = loadProfiles(findRoot(import.meta.dir)).get(name)
  if (!lp) throw new Error(`the ${name} profile is missing`)
  return lp
}
/** the profile's prepare as one script: its stages' scripts, in order */
const prepareScript = (p: Profile) => (typeof p.prepare === "string" ? p.prepare : p.prepare.map((s) => s.run).join("\n"))
const text = (name: string, file: string) => new TextDecoder().decode(profile(name).files.find((f) => f.name === file)?.content ?? new Uint8Array())
const fileAt = (name: string, file: string) => path.join(profile(name).dir, profile(name).profile.files ?? "", file)

/** zsh, the Mac's, with no startup files: `script`, with $1 the file it is given */
const zsh = (script: string, file: string, env: Record<string, string> = {}) =>
  Bun.spawnSync(["/bin/zsh", "-f", "-c", script, "zsh", file], { env: { PATH: "/usr/bin:/bin", ...env }, stderr: "pipe" })

const OMZ = "https://github.com/ohmyzsh/ohmyzsh/archive/083c339e0622bfc144b66ebf1a2e8dbe7d2ada0d.tar.gz"
const OMZ_SHA = "cb7965be44c410d99f734748db512d29c3c618b94dd4390045db7d42679c3ba6"

// each sandbox's user, the terminal's: their ~/.zshrc, and the plugins for the tools they have
const USERS = [
  { profile: "linux", rc: "home/learner/.zshrc", plugins: "git docker rust", theme: "home/learner/.oh-my-zsh/custom/themes/switchyard.zsh-theme" },
  { profile: "docker", rc: "root/.zshrc", plugins: "git docker", theme: "root/.oh-my-zsh/custom/themes/switchyard.zsh-theme" },
]

for (const u of USERS) {
  it(`gives the ${u.profile} sandbox's user Oh My Zsh's own ~/.zshrc: its theme, updates off, and plugins ${u.plugins}`, () => {
    const home = fs.mkdtempSync(path.join(os.tmpdir(), "sy-omz-"))
    try {
      // Oh My Zsh where its installer puts it, as a stub that says what it was asked for, and turns
      // on what the lines after it turn off
      fs.mkdirSync(path.join(home, ".oh-my-zsh"))
      fs.writeFileSync(
        path.join(home, ".oh-my-zsh/oh-my-zsh.sh"),
        "print -r -- \"$ZSH theme=$ZSH_THEME plugins=$plugins update=$(zstyle -s ':omz:update' mode m; print $m) magic=$DISABLE_MAGIC_FUNCTIONS\"\nsetopt nomatch multios equals\nunsetopt interactive_comments\n",
      )
      const r = zsh('source "$1"', fileAt(u.profile, u.rc), { HOME: home })
      expect(`${r.stdout}${r.stderr}`).toBe(`${home}/.oh-my-zsh theme=switchyard plugins=${u.plugins} update=disabled magic=true\n`)
    } finally {
      fs.rmSync(home, { recursive: true, force: true })
    }
  })

  it(`draws the ${u.profile} sandbox's prompt from its own theme: ➜ learner@node1:~/lab, then the git status`, () => {
    // the theme, where Oh My Zsh looks for custom ones, as Oh My Zsh loads it: colors on, and
    // git_prompt_info printing the branch of a repository with changes in it
    const script = [
      "autoload -U colors && colors",
      "setopt prompt_subst",
      'git_prompt_info() { print -rn -- "${ZSH_THEME_GIT_PROMPT_PREFIX}main${ZSH_THEME_GIT_PROMPT_DIRTY}${ZSH_THEME_GIT_PROMPT_SUFFIX}" }',
      'source "$1"',
      'cd "$HOME"',
      'true; print -rn -- "${(%%)PROMPT}|"',
      'false; print -rn -- "${(%%)PROMPT}"',
    ].join("\n")
    const home = fs.mkdtempSync(path.join(os.tmpdir(), "sy-theme-"))
    try {
      const r = zsh(script, fileAt(u.profile, u.theme), { HOME: home })
      const [ok, failed] = r.stdout.toString().split("|")
      const E = String.fromCharCode(27)
      // the arrow green after a command that worked and red after one that failed, as robbyrussell's
      expect(ok.startsWith(`${E}[01;32m➜`)).toBe(true)
      expect(failed.startsWith(`${E}[01;31m➜`)).toBe(true)
      // the tests run as a user, not root: their name, and a $
      const plain = ok.replace(new RegExp(`${E}\\[[0-9;]*m`, "g"), "")
      expect(`${plain}${r.stderr}`).toMatch(/^➜ [^@\s]+@[^:\s]+:~ git:\(main ✗\)\$ $/)
    } finally {
      fs.rmSync(home, { recursive: true, force: true })
    }
    // the Linux prompt names whoever is logged in, root too; the Docker sandbox's terminal is
    // root's, shown as learner. Both end in # for root
    if (u.profile === "linux") {
      expect(text(u.profile, u.theme)).toContain("%n@%m")
      expect(text(u.profile, u.theme)).not.toContain("learner.%n")
    } else expect(text(u.profile, u.theme)).toContain("%(!.learner.%n)@%m")
    expect(text(u.profile, u.theme)).toContain("%(!.#.$) '")
    expect(text(u.profile, u.rc)).toContain('ZSH_THEME="switchyard"\n')
  })
}

// every zsh a terminal opens: the users' with Oh My Zsh, and root's bare one in the Linux sandbox
const RCS = [...USERS, { profile: "linux", rc: "root/.zshrc" }]

for (const t of RCS) {
  it(`runs a lesson's bash commands in zsh with the ${t.profile} sandbox's ${t.rc} as bash runs them`, () => {
    const home = fs.mkdtempSync(path.join(os.tmpdir(), "sy-omz-"))
    try {
      fs.mkdirSync(path.join(home, ".oh-my-zsh"))
      fs.writeFileSync(path.join(home, ".oh-my-zsh/oh-my-zsh.sh"), "setopt nomatch multios equals\nunsetopt interactive_comments\n")
      const lines = [
        // a word with * or ? that matches no file stays as typed, as a URL in a lesson's curl
        "print -r -- curl http://localhost:8080/?q=1 *.nothing",
        // # starts a comment
        "print -r -- commented # not this",
        // $var splits into words
        'v="a b"; for w in $v; do print -r -- "[$w]"; done',
        // echo leaves \n alone without -e
        "echo 'x\\ny'",
        // == compares, where zsh would look for a command named =
        "[ a == a ] && print -r -- equal",
        // >file in a pipe sends the output to the file alone
        'print -r -- to-file >"$HOME/f" | cat; cat "$HOME/f"',
        // time prints real, user and sys a line each
        "time /usr/bin/true",
        // ${PIPESTATUS[0]} is the first command's status, and $? the last's, as before
        '(exit 3) | true; echo "exit ${PIPESTATUS[0]}"; false; echo "rc $?"',
        // $EPOCHREALTIME is the clock in seconds, with a fraction
        "case $EPOCHREALTIME in [0-9]*.[0-9]*) echo clock ;; esac",
      ]
      const r = zsh(`source "$1"; ${lines.join("\n")}`, fileAt(t.profile, t.rc), { HOME: home })
      expect(`${r.stdout}${r.stderr}`).toMatch(
        /^curl http:\/\/localhost:8080\/\?q=1 \*\.nothing\ncommented\n\[a\]\n\[b\]\nx\\ny\nequal\nto-file\nexit 3\nrc 1\nclock\n\nreal\t\d+\.\d{3}s\nuser\t\d+\.\d{3}s\nsys\t\d+\.\d{3}s\n$/,
      )
    } finally {
      fs.rmSync(home, { recursive: true, force: true })
    }
  })
}

it("keeps the bash prompt and history out of zsh, which draws its own and keeps its own", () => {
  for (const name of ["linux", "docker"]) {
    // as zsh runs /etc/profile on a login: the theme's prompt and ~/.zsh_history follow
    const r = zsh(
      `emulate sh -c '. "$1"'; /usr/bin/env | /usr/bin/grep -E '^(PS1|HISTFILE)=' || print -r -- none`,
      fileAt(name, "etc/profile.d/switchyard.sh"),
      {
        SWITCHYARD_MOTD: "1",
      },
    )
    expect(`${name} ${r.stdout}${r.stderr}`).toBe(`${name} none\n`)
  }
  // and bash, as before, shows the user and host
  const r = Bun.spawnSync(["/bin/sh", "-c", '. "$1"; printf %s "$PS1"', "sh", fileAt("docker", "etc/profile.d/switchyard.sh")], {
    env: { PATH: "/usr/bin:/bin", SWITCHYARD_MOTD: "1" },
  })
  expect(r.stdout.toString()).toContain("@\\h")
})

it("installs the whole of Oh My Zsh, pinned, where its installer would, for the learner", () => {
  const s = prepareScript(profile("linux").profile)
  expect(s).toContain(`f=$(get ${OMZ} ${OMZ_SHA})`)
  expect(s).toContain('tar -xzf "$f" -C /home/learner/.oh-my-zsh --strip-components=1 --no-same-owner\n')
  // writable by its owner alone, as the installer's umask leaves it, or zsh's completion warns at each start
  expect(s).toContain("chmod -R go-w /home/learner/.oh-my-zsh\n")
  expect(s).toContain("chown -R learner: /home/learner/.oh-my-zsh /home/learner/.zshenv /home/learner/.zprofile /home/learner/.zshrc")
  expect(s).not.toContain("/usr/share/oh-my-zsh")
})

it("opens the Docker sandbox's terminal in zsh, with Oh My Zsh pinned and checked, for root", () => {
  const p = profile("docker").profile
  const s = prepareScript(p)
  expect(p.shell).toEqual(["zsh", "-l"])
  expect(s).toContain("apk add bash bash-completion zsh ")
  expect(s).toContain(`omz=$(fetch ${OMZ})`)
  expect(s).toContain(`echo "${OMZ_SHA}  $omz" | sha256sum -c >/dev/null`)
  expect(s).toContain('mkdir -p /root/.oh-my-zsh && tar -xzof "$omz" --strip-components=1 -C /root/.oh-my-zsh && chmod -R go-w /root/.oh-my-zsh\n')
  // root's login shell is left as it is, so `ssh node2 <command>` runs as before
  expect(s).not.toContain("chsh")
  expect(text("docker", "root/.zshrc")).toContain('export ZSH="$HOME/.oh-my-zsh"\n')
})
