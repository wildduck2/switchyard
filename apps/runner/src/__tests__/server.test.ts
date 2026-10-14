import { expect, it } from "bun:test"
import { spawnSync } from "node:child_process"
import { EventEmitter } from "node:events"
import fs from "node:fs"
import net from "node:net"
import os from "node:os"
import path from "node:path"

import { PROTOCOL, type ServerMsg, STOPPED } from "@switchyard/kit/protocol"

import { hostCheck } from "../address"
import type { Sandbox, Shell } from "../sandbox"
import { originOk, protocolAdvice, startServer } from "../server"

const freePort = () =>
  new Promise<number>((resolve) => {
    const s = net.createServer().listen(0, "127.0.0.1", () => {
      const { port } = s.address() as net.AddressInfo
      s.close(() => resolve(port))
    })
  })

/** a sandbox with nothing running, for tests of the connection itself */
const idleSandbox = () =>
  Object.assign(new EventEmitter(), {
    info: STOPPED,
    profilesInfo: () => [],
    wanted: () => ({}),
    openShell: async () => {
      throw new Error("no shell")
    },
    exec: async () => ({ code: 0, stdout: "", stderr: "" }),
  }) as unknown as Sandbox

/** a socket to the runner on 127.0.0.1 that says it is for `host`; resolves to its first message, or how it closed */
const firstAnswer = (port: number, host: string) =>
  new Promise<string>((resolve) => {
    const ws = new WebSocket(`ws://127.0.0.1:${port}/`, { headers: { Host: host } } as unknown as string[])
    ws.onopen = () => ws.send(JSON.stringify({ t: "hello", token: "t", protocol: PROTOCOL }))
    ws.onmessage = (e) => {
      resolve((JSON.parse(String(e.data)) as ServerMsg).t)
      ws.close()
    }
    ws.onclose = (e) => resolve(`closed ${e.code}`)
  })

it("refuses a socket whose Host names something else, and says how to allow a name that is this machine", async () => {
  const port = await freePort()
  const logs: string[] = []
  const server = startServer(idleSandbox(), { port, token: "t", origins: [], version: "0", idleMinutes: 0 }, (l) => logs.push(l))
  try {
    expect(await firstAnswer(port, `evil.test:${port}`)).toStartWith("closed")
    expect(logs).toEqual([`Refused a connection for host evil.test:${port}. If that is this machine, start the runner with --url http://evil.test:${port}`])
    expect(await firstAnswer(port, `127.0.0.1:${port}`)).toBe("welcome")
  } finally {
    server.stop(true)
  }
})

it("lets in a socket whose Host its check takes, such as the runner's URL", async () => {
  const port = await freePort()
  const hostOk = hostCheck({ host: "0.0.0.0", port, url: `http://sandbox.example.test:${port}` }, () => [])
  const server = startServer(idleSandbox(), { port, hostOk, token: "t", origins: [], version: "0", idleMinutes: 0 }, () => {})
  try {
    expect(await firstAnswer(port, `sandbox.example.test:${port}`)).toBe("welcome")
    expect(await firstAnswer(port, `other.example.test:${port}`)).toStartWith("closed")
  } finally {
    server.stop(true)
  }
})

/** a certificate for 127.0.0.1 that lasts a day, made with openssl; null where there is none */
function selfSigned(): { cert: string; key: string; dir: string } | null {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "switchyard-tls-"))
  const cert = path.join(dir, "cert.pem")
  const key = path.join(dir, "key.pem")
  const made = spawnSync(
    "openssl",
    [
      "req",
      "-x509",
      "-newkey",
      "rsa:2048",
      "-nodes",
      "-keyout",
      key,
      "-out",
      cert,
      "-days",
      "1",
      "-subj",
      "/CN=127.0.0.1",
      "-addext",
      "subjectAltName=IP:127.0.0.1",
    ],
    { stdio: "ignore" },
  )
  if (made.status === 0) return { cert, key, dir }
  fs.rmSync(dir, { recursive: true, force: true })
  return null
}

it.skipIf(spawnSync("openssl", ["version"]).status !== 0)("serves https and wss from the given PEM files, and its refusals name an https URL", async () => {
  const tls = selfSigned()
  if (!tls) throw new Error("openssl made no certificate")
  const port = await freePort()
  const logs: string[] = []
  const server = startServer(idleSandbox(), { port, tls, token: "t", origins: [], version: "0", idleMinutes: 0 }, (l) => logs.push(l))
  try {
    const res = await fetch(`https://127.0.0.1:${port}/health`, { tls: { rejectUnauthorized: false } } as RequestInit)
    expect(await res.json()).toMatchObject({ ok: true, protocol: PROTOCOL })
    const answer = (host: string) =>
      new Promise<string>((resolve) => {
        const ws = new WebSocket(`wss://127.0.0.1:${port}/`, { headers: { Host: host }, tls: { rejectUnauthorized: false } } as unknown as string[])
        ws.onopen = () => ws.send(JSON.stringify({ t: "hello", token: "t", protocol: PROTOCOL }))
        ws.onmessage = (e) => {
          resolve((JSON.parse(String(e.data)) as ServerMsg).t)
          ws.close()
        }
        ws.onclose = (e) => resolve(`closed ${e.code}`)
      })
    expect(await answer(`127.0.0.1:${port}`)).toBe("welcome")
    expect(await answer(`evil.test:${port}`)).toStartWith("closed")
    expect(logs.at(-1)).toEndWith(`start the runner with --url https://evil.test:${port}`)
  } finally {
    server.stop(true)
    fs.rmSync(tls.dir, { recursive: true, force: true })
  }
})

it("listens on the address it is given", async () => {
  const port = await freePort()
  const server = startServer(idleSandbox(), { port, host: "0.0.0.0", token: "t", origins: [], version: "0", idleMinutes: 0 }, () => {})
  try {
    expect(server.hostname).toBe("0.0.0.0")
    expect((await fetch(`http://127.0.0.1:${port}/health`)).status).toBe(200)
  } finally {
    server.stop(true)
  }
})

it("checks the origin", () => {
  expect(originOk(null, [])).toBe(true)
  expect(originOk("http://localhost:5173", [])).toBe(true)
  expect(originOk("https://switchyard.vercel.app", ["https://switchyard.vercel.app"])).toBe(true)
  expect(originOk("https://switchyard.vercel.app/", ["https://switchyard.vercel.app"])).toBe(true)
  expect(originOk("https://evil.test", ["https://switchyard.vercel.app"])).toBe(false)
  expect(originOk("http://localhost.evil.test", [])).toBe(false)
})

it("tells the side that is behind which fix is theirs", () => {
  // the app is newer, so the runner is the old one and restarting it is what helps
  expect(protocolAdvice(PROTOCOL + 1)).toContain("bunx switchyard-runner@latest")
  expect(protocolAdvice(PROTOCOL + 1)).not.toContain("Reload")
  // the runner is newer, so the page is a stale tab and no amount of restarting the runner helps
  expect(protocolAdvice(PROTOCOL - 1)).toContain("Reload the page")
  expect(protocolAdvice(PROTOCOL - 1)).not.toContain("bunx")
  // both numbers are in the message either way, since they are what a bug report needs
  for (const p of [PROTOCOL + 1, PROTOCOL - 1]) {
    expect(protocolAdvice(p)).toContain(`speaks protocol ${PROTOCOL}`)
    expect(protocolAdvice(p)).toContain(`the app speaks ${p}`)
  }
})

it("closes a terminal that was closed while it opened, and tells the app it exited", async () => {
  const calls: unknown[][] = []
  let opened: ((s: Shell) => void) | undefined
  let closes = 0
  const shell: Shell = { write() {}, resize() {}, close: () => void closes++, onData() {}, onExit() {} }
  const sandbox = Object.assign(new EventEmitter(), {
    info: STOPPED,
    profilesInfo: () => [],
    wanted: () => ({}),
    openShell: (...args: unknown[]) => {
      calls.push(args)
      return new Promise<Shell>((r) => (opened = r))
    },
    exec: async () => ({ code: 0, stdout: "", stderr: "" }),
  }) as unknown as Sandbox
  const port = await freePort()
  const server = startServer(sandbox, { port, token: "t", origins: [], version: "0", idleMinutes: 0 }, () => {})
  const got: ServerMsg[] = []
  const ws = new WebSocket(`ws://127.0.0.1:${port}/`)
  ws.onmessage = (e) => got.push(JSON.parse(String(e.data)) as ServerMsg)
  const send = (m: object) => ws.send(JSON.stringify(m))
  const until = async (ok: () => boolean) => {
    for (let i = 0; i < 400 && !ok(); i++) await Bun.sleep(5)
    expect(ok()).toBe(true)
  }
  try {
    await new Promise((r) => (ws.onopen = r))
    send({ t: "hello", token: "t", protocol: PROTOCOL })
    await until(() => got.some((m) => m.t === "welcome"))
    send({ t: "term.start", term: "node1", node: 1, cols: 80, rows: 24 })
    await until(() => !!opened)
    expect(calls).toEqual([[1, 80, 24]])
    send({ t: "term.close", term: "node1" })
    // messages are read in order, so this answer means the close has been read
    send({ t: "exec", id: 1, cmd: "true" })
    await until(() => got.some((m) => m.t === "result"))
    opened?.(shell)
    await until(() => got.some((m) => m.t === "term.exit"))
    expect(closes).toBe(1)
    expect(got.filter((m) => m.t === "term.exit")).toEqual([{ t: "term.exit", term: "node1", code: 0 }])
  } finally {
    ws.close()
    server.stop(true)
  }
})

it("opens the user's terminal when an app asks for root's", async () => {
  const calls: unknown[][] = []
  const shell: Shell = { write() {}, resize() {}, close() {}, onData() {}, onExit() {} }
  const sandbox = Object.assign(new EventEmitter(), {
    info: STOPPED,
    profilesInfo: () => [],
    wanted: () => ({}),
    openShell: async (...args: unknown[]) => {
      calls.push(args)
      return shell
    },
    exec: async () => ({ code: 0, stdout: "", stderr: "" }),
  }) as unknown as Sandbox
  const port = await freePort()
  const server = startServer(sandbox, { port, token: "t", origins: [], version: "0", idleMinutes: 0 }, () => {})
  const got: ServerMsg[] = []
  const ws = new WebSocket(`ws://127.0.0.1:${port}/`)
  ws.onmessage = (e) => got.push(JSON.parse(String(e.data)) as ServerMsg)
  const until = async (ok: () => boolean) => {
    for (let i = 0; i < 400 && !ok(); i++) await Bun.sleep(5)
    expect(ok()).toBe(true)
  }
  try {
    await new Promise((r) => (ws.onopen = r))
    ws.send(JSON.stringify({ t: "hello", token: "t", protocol: PROTOCOL }))
    await until(() => got.some((m) => m.t === "welcome"))
    ws.send(JSON.stringify({ t: "term.start", term: "node1", node: 1, as: "root", cols: 80, rows: 24 }))
    await until(() => calls.length > 0)
    expect(calls).toEqual([[1, 80, 24]])
  } finally {
    ws.close()
    server.stop(true)
  }
})

it("says nothing of the sandbox on /health, so no page that is not paired learns the editor's token", async () => {
  const sandbox = Object.assign(new EventEmitter(), {
    info: { ...STOPPED, phase: "ready", profile: "linux", editor: { port: 8090, token: "tok".repeat(11) } },
    profilesInfo: () => [],
    openShell: async () => {
      throw new Error("no shell")
    },
    exec: async () => ({ code: 0, stdout: "", stderr: "" }),
  }) as unknown as Sandbox
  const port = await freePort()
  const server = startServer(sandbox, { port, token: "t", origins: [], version: "0", idleMinutes: 0 }, () => {})
  try {
    const res = await fetch(`http://127.0.0.1:${port}/health`)
    expect(res.status).toBe(200)
    const text = await res.text()
    expect(JSON.parse(text)).toMatchObject({ ok: true, protocol: PROTOCOL })
    expect(text).not.toContain("tok")
  } finally {
    server.stop(true)
  }
})

it("sends what the sandbox logs to every page, and replays it to one that connects later, printing it only once", async () => {
  const sandbox = Object.assign(new EventEmitter(), {
    info: STOPPED,
    profilesInfo: () => [],
    wanted: () => ({}),
    openShell: async () => {
      throw new Error("no shell")
    },
    exec: async () => ({ code: 0, stdout: "", stderr: "" }),
  }) as unknown as Sandbox
  const printed: string[] = []
  const port = await freePort()
  const server = startServer(sandbox, { port, token: "t", origins: [], version: "0", idleMinutes: 0 }, (l) => printed.push(l))
  const until = async (ok: () => boolean) => {
    for (let i = 0; i < 400 && !ok(); i++) await Bun.sleep(5)
    expect(ok()).toBe(true)
  }
  const connect = async () => {
    const got: ServerMsg[] = []
    const ws = new WebSocket(`ws://127.0.0.1:${port}/`)
    ws.onmessage = (e) => got.push(JSON.parse(String(e.data)) as ServerMsg)
    await new Promise((r) => (ws.onopen = r))
    ws.send(JSON.stringify({ t: "hello", token: "t", protocol: PROTOCOL }))
    return { ws, got }
  }
  const lines = (got: ServerMsg[]) => got.flatMap((m) => (m.t === "log" ? [m.line] : []))
  const line = "Installing Docker Engine 29.8.1"
  const first = await connect()
  try {
    await until(() => first.got.some((m) => m.t === "welcome"))
    sandbox.emit("log", line)
    await until(() => lines(first.got).includes(line))
    const later = await connect()
    try {
      await until(() => lines(later.got).includes(line))
      expect(later.got[0]?.t).toBe("welcome")
    } finally {
      later.ws.close()
    }
    // the sandbox's own logger printed it to the runner's console already
    expect(printed).not.toContain(line)
  } finally {
    first.ws.close()
    server.stop(true)
  }
})

it("tells every page the wanted add-ons when it connects and whenever they change, and passes a page's set on", async () => {
  const asked: [string, string[]][] = []
  const sandbox = Object.assign(new EventEmitter(), {
    info: STOPPED,
    profilesInfo: () => [],
    wanted: () => ({ linux: ["docker"] }),
    setAddons: async (profile: string, addons: string[]) => {
      asked.push([profile, addons])
      return STOPPED
    },
    openShell: async () => {
      throw new Error("no shell")
    },
    exec: async () => ({ code: 0, stdout: "", stderr: "" }),
  }) as unknown as Sandbox
  const port = await freePort()
  const server = startServer(sandbox, { port, token: "t", origins: [], version: "0", idleMinutes: 0 }, () => {})
  const got: ServerMsg[] = []
  const ws = new WebSocket(`ws://127.0.0.1:${port}/`)
  ws.onmessage = (e) => got.push(JSON.parse(String(e.data)) as ServerMsg)
  const until = async (ok: () => boolean) => {
    for (let i = 0; i < 400 && !ok(); i++) await Bun.sleep(5)
    expect(ok()).toBe(true)
  }
  try {
    await new Promise((r) => (ws.onopen = r))
    ws.send(JSON.stringify({ t: "hello", token: "t", protocol: PROTOCOL }))
    await until(() => got.some((m) => m.t === "welcome"))
    expect(got.find((m) => m.t === "welcome")).toMatchObject({ wanted: { linux: ["docker"] } })
    sandbox.emit("wanted", { linux: [] })
    await until(() => got.some((m) => m.t === "wanted"))
    expect(got.find((m) => m.t === "wanted")).toEqual({ t: "wanted", wanted: { linux: [] } })
    ws.send(JSON.stringify({ t: "addons", id: 9, profile: "linux", addons: ["rust"] }))
    await until(() => got.some((m) => m.t === "result" && m.id === 9))
    expect(asked).toEqual([["linux", ["rust"]]])
  } finally {
    ws.close()
    server.stop(true)
  }
})
