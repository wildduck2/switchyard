import type { ITerminalOptions } from "@xterm/xterm"

/** every terminal's options but its theme, which follows the page's */
export const XTERM_OPTIONS = {
  fontFamily: '"JetBrains Mono Variable", ui-monospace, SFMono-Regular, Menlo, monospace',
  fontSize: 13,
  // semibold, which JetBrains Mono's variable font draws at its own weight, and bold text a step
  // heavier than the 700 xterm would use, so it still stands out
  fontWeight: 600,
  fontWeightBold: 800,
  // rows at the font's own height, as in a terminal app: xterm's block caret fills the row, so a
  // taller one draws a caret that stands above and below the text
  lineHeight: 1,
  cursorStyle: "block",
  cursorBlink: true,
  scrollback: 5000,
  allowProposedApi: false,
  // Option-drag selects text on a Mac while a program such as vim has the mouse; Shift-drag does elsewhere
  macOptionClickForcesSelection: true,
} satisfies ITerminalOptions
