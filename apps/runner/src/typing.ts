/**
 * Typing a solution into a terminal: which of its lines verify waits on before it types the next.
 * verify types a line every 250 ms without waiting for the prompt, which no learner does, and sudo
 * runs its command in a pseudo-terminal of its own (use_pty, Ubuntu's default) and relays the
 * terminal to it: every line typed ahead while it runs, or waiting to be read when it starts, goes
 * to a command that reads none of them, and the shell never sees them. A slow `sudo systemctl
 * enable --now` lost the line after it that way, `< /dev/null` or not. The Linux course's `lab`
 * and `vm` run themselves again through sudo, so their subcommands do the same: a first `lab run`
 * that boots the lab machine lost the `useradd` lines after it, and a `vm run` the next two `vm
 * run`s. A bare `lab` or `vm` is a shell in the machine, and that shell reads the lines.
 */

/** vm's subcommands, every one of which runs again through sudo */
const VM = "boot|run|log|console|type|reboot|shutdown|stop|disk|unplug|monitor|prepare"

/**
 * sudo, or lab's or vm's subcommands, as a command: at the start of the line or after a space, ;,
 * &, |, ( or `, and before a space (lab's and vm's at the end of the line too)
 */
const sudo = new RegExp(`(^|[\\s;&|(\`])(sudo\\s|lab\\s+(run|boot|stop)(\\s|$)|vm\\s+(${VM})(\\s|$))`)

/** a heredoc's start, << or <<- and its delimiter, quoted or not; <<< is a here-string, which has no lines */
const heredoc = /(?<!<)<<(-?)\s*(['"]?)([A-Za-z_][A-Za-z0-9_]*)\2/g

/**
 * for each line, whether verify lets the shell settle after typing it: the line on which a sudo
 * command runs. That is the sudo line itself, or for a sudo that opens a heredoc, the heredoc's
 * last line, its delimiter, as the shell runs nothing before it has read the content. A
 * heredoc's lines are content, sudo in them or not.
 */
export function settleAfter(lines: string[]): boolean[] {
  // the delimiters still to come, in order, and whether the line that opened them runs sudo
  let open: { word: string; tabs: boolean }[] = []
  let opener = false
  return lines.map((line) => {
    if (open.length) {
      const [d] = open
      if ((d.tabs ? line.replace(/^\t+/, "") : line) === d.word) open = open.slice(1)
      return open.length === 0 && opener
    }
    open = [...line.matchAll(heredoc)].map((m) => ({ word: m[3], tabs: m[1] === "-" }))
    opener = sudo.test(line)
    return open.length === 0 && opener
  })
}
