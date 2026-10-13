/**
 * Reading a terminal's screen: its text, and whether its shell waits at a prompt. verify types
 * solutions into a node's terminal, and this is how it knows that one has finished.
 */

const E = String.fromCharCode(27)
const BEL = String.fromCharCode(7)

/**
 * a terminal's control sequences: CSI, such as the cursor query busybox's shell sends after its
 * prompt and zsh's bracketed paste; OSC, such as the window title Oh My Zsh sets before it; the
 * character sets; and the keypad modes, ESC = and ESC >, which zsh's line editor switches after it
 */
const escapes = new RegExp(`${E}(\\[[0-9;?]*[ -/]*[@-~]|\\][^${BEL}${E}]*(${BEL}|${E}\\\\)|[()][A-Za-z0-9]|[=>])`, "g")

/** the screen as text, without the control sequences, so a title set before a command's output does not hide it */
export const plain = (screen: string) => screen.replace(escapes, "")

/** the screen ends at a prompt: a $, # or > and a space, once the control sequences are gone */
export const atPromptEnd = (screen: string) => /[#$>] $/.test(plain(screen))

/**
 * typed first into each terminal verify opens: a plain prompt, which atPromptEnd knows whatever
 * the profile's shell and theme draw, such as Oh My Zsh's "➜  lab ". bash, zsh and busybox's sh
 * all take PS1; RPS1 empties zsh's right-hand prompt
 */
export const PLAIN_PROMPT = "PS1='$ ' RPS1=\r"
