import { afterAll, beforeAll, describe, expect, it } from "bun:test"
import { EventEmitter } from "node:events"
import net from "node:net"

import { STOPPED } from "@switchyard/kit/protocol"
import type { Server } from "bun"

import type { Sandbox } from "../sandbox"
import { startServer } from "../server"

const TOKEN = "t0K3n_-".repeat(5).slice(0, 32)

const freePort = () =>
  new Promise<number>((resolve) => {
    const s = net.createServer().listen(0, "127.0.0.1", () => {
      const { port } = s.address() as net.AddressInfo
      s.close(() => resolve(port))
    })
  })

/** what the gate saw of each socket's close */
const gateCloses: number[] = []

/**
 * A stand-in for the gate in node 1: it says what it was sent, answers in gzip, redirects, sets two
 * cookies, and echoes a socket's messages, text as text and binary as binary. Its sockets take
 * 100 ms to open, so a message sent at once has to wait for them.
 */
function startGate(port: number) {
  return Bun.serve<{ host: string | null; origin: string | null; path: string }>({
    hostname: "127.0.0.1",
    port,
    async fetch(req, server) {
      const url = new URL(req.url)
      const path = `${url.pathname}${url.search}`
      if (req.headers.get("upgrade")) {
        await Bun.sleep(100)
        return server.upgrade(req, { data: { host: req.headers.get("host"), origin: req.headers.get("origin"), path } })
          ? undefined
          : new Response(null, { status: 400 })
      }
      if (url.pathname === `/${TOKEN}`) return new Response(null, { status: 302, headers: { location: `/${TOKEN}/` } })
      if (url.pathname === `/${TOKEN}/gz`) {
        return new Response(Bun.gzipSync(new TextEncoder().encode("hello ".repeat(50))), {
          headers: { "content-encoding": "gzip", "content-type": "text/plain" },
        })
      }
      if (url.pathname === `/${TOKEN}/cookies`) {
        const headers = new Headers()
        headers.append("set-cookie", "a=1; Path=/")
        headers.append("set-cookie", "b=2; Path=/")
        return new Response("ok", { headers })
      }
      return Response.json({
        method: req.method,
        path,
        host: req.headers.get("host"),
        origin: req.headers.get("origin"),
        body: req.method === "GET" ? null : await req.text(),
      })
    },
    websocket: {
      open(ws) {
        ws.send(JSON.stringify(ws.data))
      },
      message(ws, m) {
        if (m === "close-me") ws.close(4321, "bye")
        else ws.send(m)
      },
      close(_ws, code) {
        gateCloses.push(code)
      },
    },
  })
}

/** a sandbox whose node 1 has the editor at `port` */
const sandboxWith = (editor?: { port: number; token: string }) =>
  Object.assign(new EventEmitter(), {
    info: { ...STOPPED, phase: "ready", profile: "linux", editor },
    profilesInfo: () => [],
    wanted: () => ({}),
    openShell: async () => {
      throw new Error("no shell")
    },
    exec: async () => ({ code: 0, stdout: "", stderr: "" }),
  }) as unknown as Sandbox

let gate: Server<unknown>
let runner: Server<unknown>
let base: string
let wsBase: string

beforeAll(async () => {
  const gatePort = await freePort()
  gate = startGate(gatePort) as Server<unknown>
  const port = await freePort()
  runner = startServer(
    sandboxWith({ port: gatePort, token: TOKEN }),
    { port, token: "t", origins: [], version: "0", idleMinutes: 0 },
    () => {},
  ) as Server<unknown>
  base = `http://127.0.0.1:${port}`
  wsBase = `ws://127.0.0.1:${port}`
})

afterAll(() => {
  runner.stop(true)
  gate.stop(true)
})

/** a socket through the runner, with each message it gets in `got` */
async function tunnel(path: string, headers: Record<string, string> = {}) {
  const got: (string | number[])[] = []
  const ws = new WebSocket(`${wsBase}${path}`, { headers } as unknown as string[])
  ws.binaryType = "arraybuffer"
  ws.onmessage = (e) => got.push(typeof e.data === "string" ? e.data : [...new Uint8Array(e.data as ArrayBuffer)])
  const closed = new Promise<{ code: number; reason: string }>((resolve) => (ws.onclose = (e) => resolve({ code: e.code, reason: e.reason })))
  await new Promise((resolve) => (ws.onopen = resolve))
  return { ws, got, closed }
}

const until = async (ok: () => boolean) => {
  for (let i = 0; i < 400 && !ok(); i++) await Bun.sleep(5)
  expect(ok()).toBe(true)
}

describe("the editor's requests", () => {
  it("go to the gate with their method, path, query and body, and the Host the browser sent", async () => {
    const res = await fetch(`${base}/${TOKEN}/echo?x=1`, { method: "POST", body: "hi", headers: { origin: "http://elsewhere.test" } })
    expect(res.status).toBe(200)
    expect(await res.json()).toEqual({ method: "POST", path: `/${TOKEN}/echo?x=1`, host: new URL(base).host, origin: "http://elsewhere.test", body: "hi" })
  })

  it("come back compressed when the gate compressed them", async () => {
    const raw = await fetch(`${base}/${TOKEN}/gz`, { decompress: false } as RequestInit)
    expect(raw.headers.get("content-encoding")).toBe("gzip")
    expect([...new Uint8Array(await raw.arrayBuffer()).slice(0, 2)]).toEqual([31, 139])
    expect(await (await fetch(`${base}/${TOKEN}/gz`)).text()).toBe("hello ".repeat(50))
  })

  it("pass a redirect on rather than follow it", async () => {
    const res = await fetch(`${base}/${TOKEN}`, { redirect: "manual" })
    expect(res.status).toBe(302)
    expect(res.headers.get("location")).toBe(`/${TOKEN}/`)
  })

  it("keep each cookie the gate sets", async () => {
    const res = await fetch(`${base}/${TOKEN}/cookies`)
    expect(res.headers.getSetCookie()).toEqual(["a=1; Path=/", "b=2; Path=/"])
  })

  it("are not found under any other token, or when the sandbox has no editor", async () => {
    expect((await fetch(`${base}/${"x".repeat(32)}/echo`)).status).toBe(404)
    expect((await fetch(`${base}/${TOKEN.slice(0, 31)}/echo`)).status).toBe(404)
    expect((await fetch(`${base}/`)).status).toBe(404)
    const port = await freePort()
    const bare = startServer(sandboxWith(undefined), { port, token: "t", origins: [], version: "0", idleMinutes: 0 }, () => {})
    try {
      expect((await fetch(`http://127.0.0.1:${port}/${TOKEN}/echo`)).status).toBe(404)
    } finally {
      bare.stop(true)
    }
  })

  it("are refused for a Host that does not name the runner", async () => {
    expect((await fetch(`${base}/${TOKEN}/echo`, { headers: { host: "evil.test" } })).status).toBe(403)
  })

  it("get 502 when the gate does not answer", async () => {
    const [port, nothing] = [await freePort(), await freePort()]
    const lost = startServer(sandboxWith({ port: nothing, token: TOKEN }), { port, token: "t", origins: [], version: "0", idleMinutes: 0 }, () => {})
    try {
      expect((await fetch(`http://127.0.0.1:${port}/${TOKEN}/echo`)).status).toBe(502)
    } finally {
      lost.stop(true)
    }
  })
})

describe("the editor's sockets", () => {
  it("reach the gate with the Host and Origin the browser sent, from any origin, and carry text as text and binary as binary", async () => {
    const t = await tunnel(`/${TOKEN}/sock?q=1`, { Origin: "http://elsewhere.test" })
    try {
      // sent before the gate's side is open: it waits, and arrives after the gate's hello
      t.ws.send("early")
      await until(() => t.got.length >= 2)
      expect(JSON.parse(String(t.got[0]))).toEqual({ host: new URL(base).host, origin: "http://elsewhere.test", path: `/${TOKEN}/sock?q=1` })
      expect(t.got[1]).toBe("early")
      t.ws.send(new Uint8Array([1, 2, 3]))
      await until(() => t.got.length >= 3)
      expect(t.got[2]).toEqual([1, 2, 3])
    } finally {
      t.ws.close()
    }
  })

  it("close when the gate closes, with the gate's code and reason", async () => {
    const t = await tunnel(`/${TOKEN}/sock`)
    await until(() => t.got.length >= 1)
    t.ws.send("close-me")
    expect(await t.closed).toEqual({ code: 4321, reason: "bye" })
  })

  it("close the gate's side when the browser closes, with the browser's code", async () => {
    const t = await tunnel(`/${TOKEN}/sock`)
    await until(() => t.got.length >= 1)
    const before = gateCloses.length
    t.ws.close(4000, "done")
    await until(() => gateCloses.length > before)
    expect(gateCloses.at(-1)).toBe(4000)
  })

  it("close with 1011 when the gate does not answer", async () => {
    const [port, nothing] = [await freePort(), await freePort()]
    const lost = startServer(sandboxWith({ port: nothing, token: TOKEN }), { port, token: "t", origins: [], version: "0", idleMinutes: 0 }, () => {})
    try {
      const ws = new WebSocket(`ws://127.0.0.1:${port}/${TOKEN}/sock`)
      const closed = await new Promise<number>((resolve) => (ws.onclose = (e) => resolve(e.code)))
      expect(closed).toBe(1011)
    } finally {
      lost.stop(true)
    }
  })

  it("never open under any other token, nor anywhere but / for the app's own socket", async () => {
    for (const path of [`/${"x".repeat(32)}/sock`, "/elsewhere"]) {
      const ws = new WebSocket(`${wsBase}${path}`)
      const opened = await new Promise<boolean>((resolve) => {
        ws.onopen = () => resolve(true)
        ws.onclose = () => resolve(false)
      })
      ws.close()
      expect(opened).toBe(false)
    }
  })
})
