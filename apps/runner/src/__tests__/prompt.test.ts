import { expect, it } from "bun:test"

import { atPromptEnd, PLAIN_PROMPT, plain } from "../prompt"

const E = String.fromCharCode(27)
const BEL = String.fromCharCode(7)

it("knows a prompt by its last $, # or > and a space, past the sequences shells send after it", () => {
  expect(atPromptEnd("learner@node1:~/lab$ ")).toBe(true)
  expect(atPromptEnd("root@node1:~# ")).toBe(true)
  expect(atPromptEnd("> ")).toBe(true)
  // busybox's sh asks where the cursor is
  expect(atPromptEnd(`$ ${E}[6n`)).toBe(true)
  // zsh with Oh My Zsh: the window title before the prompt, then bracketed paste and the keypad's
  // application mode, ESC [?1h ESC =, after it
  expect(atPromptEnd(`${E}]2;root@node1: ~${BEL}${E}]1;~${BEL}$ ${E}[?2004h${E}[?1h${E}=`)).toBe(true)
  // a title ended by ESC \ rather than BEL
  expect(atPromptEnd(`${E}]2;lab${E}\\$ `)).toBe(true)
  // bash in the lab machine: systemd 259's OSC 3008 context, closing the last command and opening
  // the shell's, before each prompt (/etc/profile.d/80-systemd-osc-context.sh)
  const ctx = "machineid=0123456789abcdef0123456789abcdef;user=learner;hostname=lab1;bootid=f00d;pid=42"
  expect(atPromptEnd(`${E}]3008;end=7f2c;exit=success${E}\\${E}]3008;start=9a1b;${ctx};type=shell;cwd=/home/learner${E}\\learner@lab1:~$ `)).toBe(true)
})

it("does not take a running command, or a prompt's theme, for a prompt it knows", () => {
  expect(atPromptEnd("$ sleep 5\r\n")).toBe(false)
  expect(atPromptEnd("Pulling fs layer\r\n")).toBe(false)
  expect(atPromptEnd(`${E}[1;32m➜  ${E}[36mlab${E}[00m ${E}[?1h${E}=`)).toBe(false)
})

it("gives each shell a plain prompt it knows, with nothing on the right", () => {
  const line = PLAIN_PROMPT.replace(/\r$/, "")
  expect(PLAIN_PROMPT.endsWith("\r")).toBe(true)
  const shells: [string, string][] = [
    ["/bin/zsh", `PROMPT='%B➜ %c%b ' RPS1='%T'; ${line}; print -rn -- "\${(%)PS1}|\${(%)RPS1}"`],
    ["/bin/bash", `PS1='\\u@\\h:\\w\\$ '; ${line}; printf %s "$PS1|$RPS1"`],
    ["/bin/sh", `${line}; printf %s "$PS1|$RPS1"`],
  ]
  for (const [sh, script] of shells) {
    const r = Bun.spawnSync([sh, "-c", script], { stderr: "pipe" })
    expect(`${sh} ${r.stdout}${r.stderr}`).toBe(`${sh} $ |`)
    expect(atPromptEnd(r.stdout.toString().split("|")[0])).toBe(true)
  }
})

it("takes the control sequences out of what a command prints, such as the title Oh My Zsh sets as it starts", () => {
  // zsh with Oh My Zsh, as a node's terminal sent it for `echo __verify_1__`
  const screen = `$ ${E}[K${E}[?1h${E}=${E}[?2004he\becho __verify_1__${E}[?1l${E}>${E}[?2004l\r\r\n${E}]2;echo __verify_1__${BEL}${E}]1;echo${BEL}__verify_1__\r\n${E}]7;file://node1/root${E}\\\r${E}[0m$ `
  expect(plain(screen)).toBe("$ e\becho __verify_1__\r\r\n__verify_1__\r\n\r$ ")
  expect(/(^|[\n\r])__verify_1__\r?\n/.test(plain(screen))).toBe(true)
})
