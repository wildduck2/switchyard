import { afterAll, beforeAll, beforeEach, describe, expect, it } from "bun:test"

import { type ClientMsg, PROTOCOL, STOPPED, type ServerMsg } from "@switchyard/kit/protocol"

import { savedNode } from "../dock-node"
import { editorStore } from "../editor"
import { RunnerClient } from "../runner-client"

/** a browser's WebSocket, driven by the test: the runner answers when the test says so */
class FakeSocket {
  static OPEN = 1
  static all: FakeSocket[] = []
  readyState = 0
  sent: ClientMsg[] = []
  onopen: (() => void) | null = null
  onmessage: ((e: { data: string }) => void) | null = null
  onclose: ((e: { code: number }) => void) | null = null
  constructor(readonly url: string) {
    FakeSocket.all.push(this)
  }
  send(data: string) {
    this.sent.push(JSON.parse(data) as ClientMsg)
  }
  /** the page lets go of it; a browser fires the close event some time later */
  close() {
    this.readyState = 2
  }
  open() {
    this.readyState = 1
    this.onopen?.()
  }
  message(m: ServerMsg) {
    this.onmessage?.({ data: JSON.stringify(m) })
  }
  /** the close event, at last */
  closed(code = 1000) {
    this.readyState = 3
    this.onclose?.({ code })
  }
}

const EDITOR_A = "editorTokenOfRunnerA000000000000"
const EDITOR_B = "editorTokenOfRunnerB000000000000"
const welcome = (token: string): ServerMsg => ({
  t: "welcome",
  protocol: PROTOCOL,
  version: "0.0.0-test",
  profiles: [],
  wanted: {},
  sandbox: { ...STOPPED, phase: "ready", profile: "linux", editor: { port: 9000, token } },
})

const g = globalThis as unknown as Record<string, unknown>
const store = new Map<string, string>()
// the fakes go on as descriptors and come off the same way: a global one of these names already
// holds may be non-writable, and plain assignment onto that throws instead of replacing it
const before = new Map<string, PropertyDescriptor | undefined>()
beforeAll(() => {
  const listen = { addEventListener() {}, dispatchEvent() {} }
  const fakes: Record<string, unknown> = {
    WebSocket: FakeSocket,
    window: { ...listen, location: { protocol: "http:" } },
    document: { ...listen, visibilityState: "visible" },
    localStorage: {
      getItem: (k: string) => store.get(k) ?? null,
      setItem: (k: string, v: string) => store.set(k, v),
      removeItem: (k: string) => store.delete(k),
    },
  }
  for (const [name, value] of Object.entries(fakes)) {
    const was = Object.getOwnPropertyDescriptor(g, name)
    before.set(name, was)
    try {
      Object.defineProperty(g, name, { value, writable: true, configurable: true })
    } catch (e) {
      // a global that cannot be stood in for at all is worth naming: the runtime, not the test,
      // decides which of these four it keeps to itself, and it differs between machines
      throw new Error(`the global ${name} will not take a stand-in: ${JSON.stringify(was)}`, { cause: e })
    }
  }
})
afterAll(() => {
  for (const [name, was] of before) {
    if (was) Object.defineProperty(g, name, was)
    else Reflect.deleteProperty(g, name)
  }
})
beforeEach(() => {
  store.clear()
  FakeSocket.all = []
})

/** a client paired with runner A, which has welcomed it */
function pairedWithA() {
  const client = new RunnerClient()
  client.pair("codeA", "https://a.example")
  const a = FakeSocket.all.at(-1) as FakeSocket
  a.open()
  a.message(welcome(EDITOR_A))
  expect(client.getState().status).toBe("connected")
  return { client, a }
}

describe("RunnerClient's Run", () => {
  it("types into the current lesson's shell, and back into the profile's after", () => {
    const { client, a } = pairedWithA()
    a.message({
      t: "sandbox",
      sandbox: { ...STOPPED, phase: "ready", profile: "linux", nodes: [{ n: 1, container: "c1", phase: "ready" }] },
    })
    const typedInto = () => a.sent.filter((m) => m.t === "term.input").map((m) => (m as { term: string }).term)
    client.setShell("bash")
    client.run("ls")
    expect(typedInto().at(-1)).toBe("node1-bash")
    client.setShell(undefined)
    client.run("ls")
    expect(typedInto().at(-1)).toBe("node1")
  })

  it("keeps a command its shell cannot take yet, and types it once the shell opens", () => {
    const { client, a } = pairedWithA()
    const node = (phase: "starting" | "ready") => ({ ...STOPPED, phase, profile: "linux", nodes: [{ n: 1, container: "c1", phase }] })
    a.message({ t: "sandbox", sandbox: node("starting") })
    client.run("ls")
    expect(a.sent.filter((m) => m.t.startsWith("term."))).toEqual([])
    a.message({ t: "sandbox", sandbox: node("ready") })
    expect(a.sent.filter((m) => m.t.startsWith("term.")).map((m) => [m.t, "data" in m ? m.data : ""])).toEqual([
      ["term.start", ""],
      ["term.input", "\x15ls\r"],
    ])
  })
})

describe("RunnerClient's Run, with the editor showing", () => {
  it("leaves the dock on the terminal it types into, though no open dock hears it switch", () => {
    // the dock is closed: nothing listens for Run, and the dock Run opens reads what is kept
    const { client, a } = pairedWithA()
    a.message({
      t: "sandbox",
      sandbox: {
        ...STOPPED,
        phase: "ready",
        profile: "linux",
        nodes: [
          { n: 1, container: "c1", phase: "ready" },
          { n: 2, container: "c2", phase: "ready" },
        ],
      },
    })
    editorStore.show("/root/lab")
    client.run("ls", 2)
    expect(editorStore.get().shown).toBe(false)
    expect(savedNode()).toBe(2)
  })
})

describe("RunnerClient, paired with another runner", () => {
  it("forgets the last runner's sandbox, its editor's token too, while it connects to the new one", () => {
    const { client } = pairedWithA()
    client.pair("codeB", "https://b.example")
    expect(client.getState().url).toBe("https://b.example")
    expect(client.getState().status).toBe("connecting")
    expect(client.getState().sandbox.editor).toBeUndefined()
  })

  it("pays no heed to the last runner's socket closing after the new one has welcomed it", async () => {
    const { client, a } = pairedWithA()
    client.pair("codeB", "https://b.example")
    const b = FakeSocket.all.at(-1) as FakeSocket
    b.open()
    b.message(welcome(EDITOR_B))
    let settled = false
    const reset = client.reset("soft").finally(() => {
      settled = true
    })
    a.closed()
    await Promise.resolve()
    expect(client.getState().status).toBe("connected")
    expect(client.getState().sandbox.editor?.token).toBe(EDITOR_B)
    expect(settled).toBe(false)
    // the reset went to B, and B answers it
    const asked = b.sent.find((m) => m.t === "reset") as { id: number }
    b.message({ t: "result", id: asked.id, ok: true, data: null })
    await reset
  })

  it("stays unpaired when the socket it let go of closes", () => {
    const { client, a } = pairedWithA()
    client.unpair()
    a.closed()
    expect(client.getState().status).toBe("unpaired")
  })
})
