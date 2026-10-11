/**
 * The terminals' half of the runner connection: one session per term, a node's shell or the
 * editor, with the output it has had and when to start it. RunnerClient hands it the runner's
 * terminal messages and the sandbox's state; it talks back through `send`.
 */
import { type ClientMsg, EDITOR_TERM, nodeOfTerm, type SandboxInfo } from "@switchyard/kit/protocol"

/** output kept per term, for a view made after it arrived */
const MAX_BUFFER = 256 * 1024
/** a full terminal reset: a program that died may have left the alternate screen, mouse and focus reports on */
const RESET = "\x1bc"
const note = (s: string) => `\r\n\x1b[2m[${s}]\x1b[0m\r\n`

interface Term {
  /** a session is open on the runner, or opening */
  started: boolean
  /** a view wants this session; it starts once its node is ready */
  wanted: boolean
  /** the session exited, and the next starts when the learner asks: new views and the sandbox's updates leave it closed */
  closed: boolean
  size: { cols: number; rows: number }
  /** recent output, replayed when a view is made */
  buffer: string
  listeners: Set<(d: string) => void>
  /** the editor: the folder it opens in */
  folder?: string
  /** the editor: the session on the old folder is closing, and the next one starts when it has */
  restart?: boolean
}

export class Terms {
  private terms = new Map<string, Term>()

  constructor(
    private send: (m: ClientMsg) => void,
    /** whether node n is ready for a session */
    private ready: (node: number) => boolean,
  ) {}

  private get(term: string) {
    let t = this.terms.get(term)
    if (!t) {
      t = { started: false, wanted: false, closed: false, size: { cols: 100, rows: 30 }, buffer: "", listeners: new Set() }
      this.terms.set(term, t)
    }
    return t
  }

  private emit(term: string, d: string) {
    const t = this.get(term)
    t.buffer = (t.buffer + d).slice(-MAX_BUFFER)
    for (const l of t.listeners) l(d)
  }

  onData(term: string, l: (d: string) => void) {
    const t = this.get(term)
    t.listeners.add(l)
    return () => {
      t.listeners.delete(l)
    }
  }

  buffer(term: string) {
    return this.terms.get(term)?.buffer ?? ""
  }

  /** forget the output, and blank the views */
  clear(term: string) {
    const t = this.get(term)
    t.buffer = ""
    for (const l of t.listeners) l("\x1b[H\x1b[2J\x1b[3J")
  }

  start(term: string, cols?: number, rows?: number) {
    const t = this.get(term)
    t.wanted = true
    t.closed = false
    if (cols && rows) t.size = { cols, rows }
    const node = nodeOfTerm(term)
    if (t.started || node === null || !this.ready(node)) return
    t.started = true
    this.send({ t: "term.start", term, node, ...t.size, ...(term === EDITOR_TERM && t.folder ? { folder: t.folder } : {}) })
  }

  /** a view was made: its session starts, unless the last one exited and waits for Enter */
  attach(term: string, cols: number, rows: number) {
    const t = this.get(term)
    t.size = { cols, rows }
    if (!t.closed) this.start(term)
  }

  input(term: string, data: string) {
    const t = this.get(term)
    if (!t.started) {
      if (data === "\r") this.start(term)
      return
    }
    this.send({ t: "term.input", term, data })
  }

  resize(term: string, cols: number, rows: number) {
    const t = this.get(term)
    // bash redraws its prompt on every SIGWINCH, so only send real changes
    if (cols === t.size.cols && rows === t.size.rows && t.started) return
    t.size = { cols, rows }
    if (t.started) this.send({ t: "term.resize", term, cols, rows })
  }

  /**
   * Open the editor on `folder`. A session on another folder is closed, and the new one starts
   * when the runner says the old one has exited, so the two never overlap. An editor that exited
   * opens again.
   */
  editorFolder(folder: string) {
    const t = this.get(EDITOR_TERM)
    const moved = t.folder !== folder
    t.folder = folder
    if (t.closed) return this.start(EDITOR_TERM)
    if (!moved || !t.started || t.restart) return
    t.restart = true
    this.send({ t: "term.close", term: EDITOR_TERM })
  }

  /* ---------- from the runner ---------- */

  data(term: string, d: string) {
    const t = this.terms.get(term)
    if (t && !t.restart) this.emit(term, d)
  }

  exit(term: string) {
    const t = this.terms.get(term)
    if (!t?.started) return
    t.started = false
    if (t.restart) {
      t.restart = false
      t.buffer = ""
      this.emit(term, RESET)
      this.start(term)
      return
    }
    t.closed = true
    this.emit(term, term === EDITOR_TERM ? RESET + note("the editor closed, press Enter to open it again") : note("shell exited, press Enter for a new one"))
  }

  /** sessions on nodes that are gone end; the ones views want start on nodes that are ready, unless they exited */
  sandbox(info: SandboxInfo) {
    for (const [term, t] of this.terms) {
      const node = nodeOfTerm(term)
      if (!t.started || info.nodes.some((n) => n.n === node)) continue
      t.started = false
      t.restart = false
      this.emit(term, term === EDITOR_TERM ? RESET + note("the sandbox stopped, press Enter to open the editor again") : note(`node ${node} was removed`))
    }
    for (const [term, t] of this.terms) if (t.wanted && !t.started && !t.closed) this.start(term)
  }

  /** the connection closed, and every session with it */
  disconnected() {
    for (const t of this.terms.values()) {
      t.started = false
      t.restart = false
    }
  }
}
