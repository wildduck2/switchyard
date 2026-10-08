/**
 * Reading a pasted terminal session back apart.
 *
 * A ```console block is written the way a terminal looks: a line that starts with a prompt is what
 * someone typed, and everything else is what came back. Two things need that split — the renderer,
 * which colours the two differently, and the copy button, which must hand over only the commands,
 * since what lands in the clipboard should be something you can paste into a shell.
 */

export type ConsoleLine = { kind: "command"; prompt: string; text: string } | { kind: "output"; text: string }

/**
 * A prompt is `$` or a PowerShell `PS C:\>`, followed by a space or the end of the line.
 *
 * Requiring the space is what keeps output that merely begins with a dollar sign — a shell
 * variable in an error message, a price in a table — from being painted and copied as though
 * someone had typed it. The prompt is kept rather than assumed, because the Windows lessons show
 * sessions that are not `$` and a command is only recognisable under the prompt it was typed at.
 */
const PROMPT = /^(\$|PS [A-Za-z]:[^>]*>)(?: (.*))?$/

export function parseConsole(code: string): ConsoleLine[] {
  return code.split("\n").map((l) => {
    const m = PROMPT.exec(l)
    return m ? ({ kind: "command", prompt: m[1], text: m[2] ?? "" } as const) : ({ kind: "output", text: l } as const)
  })
}

/** just the commands, in the order they were run — what the copy button hands over */
export function consoleCommands(code: string): string {
  const out: string[] = []
  for (const l of parseConsole(code)) if (l.kind === "command" && l.text) out.push(l.text)
  return out.join("\n")
}

export type ConsoleRun = { kind: "command"; prompt: string; text: string } | { kind: "output"; lines: string[] }

/**
 * The same session, with each stretch of output gathered into one block.
 *
 * The two halves want opposite treatment. A command has to be readable to the end, so it wraps;
 * output is usually a table whose columns only line up if it does not, so it keeps its line breaks
 * and scrolls sideways when it is wide. Those cannot both happen in one scrolling box — whatever
 * wraps would wrap at the width of the widest line in the box, not at the width on screen — so
 * each stretch of output gets a box of its own and the commands stay outside them all.
 */
export function consoleRuns(code: string): ConsoleRun[] {
  const out: ConsoleRun[] = []
  for (const l of parseConsole(code)) {
    if (l.kind === "command") {
      out.push({ kind: "command", prompt: l.prompt, text: l.text })
      continue
    }
    const last = out[out.length - 1]
    if (last?.kind === "output") last.lines.push(l.text)
    else out.push({ kind: "output", lines: [l.text] })
  }
  return out
}
