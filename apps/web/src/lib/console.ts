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
  const lines = code.split("\n")
  const out: ConsoleLine[] = []
  for (let i = 0; i < lines.length; i++) {
    const m = PROMPT.exec(lines[i])
    if (!m) {
      out.push({ kind: "output", text: lines[i] })
      continue
    }
    let text = m[2] ?? ""
    // A line ending in a backslash is continued on the next one, which is how the shell read it and
    // so how it has to be copied — the alternative is a clipboard holding half a command. The
    // continuation keeps its newline, because the backslash before it is only valid with one.
    while (text.endsWith("\\") && i + 1 < lines.length && !PROMPT.test(lines[i + 1])) {
      i++
      text += `\n${lines[i]}`
    }
    out.push({ kind: "command", prompt: m[1], text })
  }
  return out
}

/**
 * Just the commands, in the order they were run — what the copy button hands over.
 *
 * One entry per command, not per line: a command continued over three lines is one of these, so the
 * length is the number of things the reader would be running, which is what the button says.
 */
export function consoleCommandList(code: string): string[] {
  const out: string[] = []
  for (const l of parseConsole(code)) if (l.kind === "command" && l.text) out.push(l.text)
  return out
}

export const consoleCommands = (code: string): string => consoleCommandList(code).join("\n")

/**
 * Whether a session's command can be typed into a shell on its own, which is what its Run button does.
 *
 * A heredoc (`cat > f <<'EOF'`) or a quote left open goes on in the lines the session shows after
 * the command, as though they were output, so typing the command alone would leave the shell
 * waiting for the rest. A `<NAME>` outside quotes is a placeholder the docs leave to fill in, which
 * the shell would read as redirections. A `#` that starts a word begins a comment, and a quote
 * after it is text.
 */
export function runnableCommand(text: string): boolean {
  if (!text.trim() || /(^|[^<])<<-?\s*(['"]?)[A-Za-z_]\w*\2(?!\w)/.test(text)) return false
  let quote = ""
  for (let i = 0; i < text.length; i++) {
    const c = text[i]
    if (quote === "'") {
      if (c === "'") quote = ""
    } else if (c === "\\") i++
    else if (quote === '"') {
      if (c === '"') quote = ""
    } else if (c === "'" || c === '"') quote = c
    else if (c === "#" && (i === 0 || /[\s;&|(]/.test(text[i - 1]))) break
    else if (c === "<" && /^<[A-Za-z][\w.-]*>/.test(text.slice(i))) return false
  }
  return quote === ""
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
