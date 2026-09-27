/**
 * A small Docker Engine API client over the local socket. No dependencies: plain
 * node:http with a socketPath, plus connection hijacking for interactive exec.
 */
import fs from "node:fs"
import http from "node:http"
import os from "node:os"
import path from "node:path"
import type { Duplex } from "node:stream"

export class DockerError extends Error {
  constructor(
    public status: number,
    msg: string,
  ) {
    super(msg)
    this.name = "DockerError"
  }
}

interface Target {
  socketPath?: string
  host?: string
  port?: number
}

function resolveTarget(): Target {
  const env = process.env.DOCKER_HOST
  if (env) {
    if (env.startsWith("unix://")) return { socketPath: env.slice("unix://".length) }
    if (env.startsWith("npipe://")) return { socketPath: env.slice("npipe://".length).replace(/\//g, "\\") }
    if (env.startsWith("tcp://")) {
      const u = new URL(env.replace(/^tcp:/, "http:"))
      return { host: u.hostname, port: Number(u.port || 2375) }
    }
  }
  if (process.platform === "win32") return { socketPath: "\\\\.\\pipe\\docker_engine" }
  const candidates = [
    "/var/run/docker.sock",
    path.join(os.homedir(), ".docker/run/docker.sock"), // Docker Desktop on macOS
    path.join(os.homedir(), ".docker/desktop/docker.sock"), // Docker Desktop on Linux
    `/run/user/${process.getuid?.() ?? 1000}/docker.sock`, // rootless
  ]
  return { socketPath: candidates.find((p) => fs.existsSync(p)) ?? candidates[0] }
}

export interface RequestOpts {
  body?: unknown
  raw?: Buffer
  contentType?: string
  timeoutMs?: number
}

export class Docker {
  private target = resolveTarget()
  private prefix = ""

  describe() {
    return this.target.socketPath ?? `tcp://${this.target.host}:${this.target.port}`
  }

  private options(method: string, p: string, headers: Record<string, string>): http.RequestOptions {
    return { ...this.target, method, path: this.prefix + p, headers: { Host: "docker", ...headers } }
  }

  /** pin the API version to what the daemon speaks */
  async negotiate() {
    const v = (await this.json<{ ApiVersion: string; Version: string }>("GET", "/version")) as { ApiVersion: string; Version: string }
    this.prefix = `/v${v.ApiVersion}`
    return v
  }

  /** send a request and return the raw response stream */
  stream(method: string, p: string, opts: RequestOpts = {}): Promise<http.IncomingMessage> {
    const body = opts.raw ?? (opts.body === undefined ? undefined : Buffer.from(JSON.stringify(opts.body)))
    const headers: Record<string, string> = {}
    if (body) {
      headers["Content-Type"] = opts.contentType ?? "application/json"
      headers["Content-Length"] = String(body.length)
    }
    return new Promise((resolve, reject) => {
      const req = http.request(this.options(method, p, headers), (res) => {
        if ((res.statusCode ?? 500) >= 400) {
          const chunks: Buffer[] = []
          res.on("data", (c) => chunks.push(c))
          res.on("end", () => {
            const text = Buffer.concat(chunks).toString()
            let msg = text
            try {
              msg = (JSON.parse(text) as { message?: string }).message ?? text
            } catch {
              /* plain text error */
            }
            reject(new DockerError(res.statusCode ?? 500, msg.trim()))
          })
          return
        }
        resolve(res)
      })
      req.on("error", reject)
      if (opts.timeoutMs) req.setTimeout(opts.timeoutMs, () => req.destroy(new Error("Docker API request timed out")))
      if (body) req.write(body)
      req.end()
    })
  }

  async buffer(method: string, p: string, opts: RequestOpts = {}) {
    const res = await this.stream(method, p, opts)
    const chunks: Buffer[] = []
    for await (const c of res) chunks.push(c as Buffer)
    return Buffer.concat(chunks)
  }

  async json<T = unknown>(method: string, p: string, opts: RequestOpts = {}): Promise<T | null> {
    const b = await this.buffer(method, p, opts)
    return b.length ? (JSON.parse(b.toString()) as T) : null
  }

  /** read a newline-delimited JSON progress stream (pull, build, commit…) */
  async progress(method: string, p: string, opts: RequestOpts, onLine: (o: Record<string, unknown>) => void) {
    const res = await this.stream(method, p, opts)
    let rest = ""
    for await (const c of res) {
      rest += (c as Buffer).toString()
      let i
      while ((i = rest.indexOf("\n")) >= 0) {
        const line = rest.slice(0, i).trim()
        rest = rest.slice(i + 1)
        if (!line) continue
        const o = JSON.parse(line) as Record<string, unknown>
        if (o.error) throw new DockerError(500, String(o.error))
        onLine(o)
      }
    }
  }

  /** POST with Upgrade: tcp and hand back the raw bidirectional socket */
  hijack(p: string, body: unknown): Promise<Duplex> {
    const data = Buffer.from(JSON.stringify(body))
    return new Promise((resolve, reject) => {
      const req = http.request(
        this.options("POST", p, {
          "Content-Type": "application/json",
          "Content-Length": String(data.length),
          Connection: "Upgrade",
          Upgrade: "tcp",
        }),
      )
      req.on("upgrade", (_res, socket, head) => {
        if (head.length) socket.unshift(head)
        resolve(socket)
      })
      req.on("response", (res) => {
        const chunks: Buffer[] = []
        res.on("data", (c) => chunks.push(c))
        res.on("end", () => reject(new DockerError(res.statusCode ?? 500, Buffer.concat(chunks).toString() || "exec start was not upgraded")))
      })
      req.on("error", reject)
      req.end(data)
    })
  }
}

/** split Docker's multiplexed stdout/stderr stream (non-TTY exec and logs) */
export function demux(buf: Buffer) {
  const out: Buffer[] = []
  const err: Buffer[] = []
  let i = 0
  while (i + 8 <= buf.length) {
    const type = buf[i]
    const size = buf.readUInt32BE(i + 4)
    const chunk = buf.subarray(i + 8, i + 8 + size)
    if (type === 2) err.push(chunk)
    else out.push(chunk)
    i += 8 + size
  }
  return { stdout: Buffer.concat(out).toString(), stderr: Buffer.concat(err).toString() }
}

/** one-file tar archive, for PUT /containers/{id}/archive */
export function tarFile(name: string, content: Buffer, mode = 0o644) {
  const header = Buffer.alloc(512)
  const put = (s: string, off: number, len: number) => header.write(s, off, Math.min(len, Buffer.byteLength(s)), "utf8")
  const oct = (n: number, len: number) => n.toString(8).padStart(len - 1, "0") + "\0"
  put(name, 0, 100)
  put(oct(mode, 8), 100, 8)
  put(oct(0, 8), 108, 8)
  put(oct(0, 8), 116, 8)
  put(oct(content.length, 12), 124, 12)
  put(oct(Math.floor(Date.now() / 1000), 12), 136, 12)
  put("        ", 148, 8)
  put("0", 156, 1)
  put("ustar\0", 257, 6)
  put("00", 263, 2)
  put("root", 265, 32)
  put("root", 297, 32)
  let sum = 0
  for (const b of header) sum += b
  put(sum.toString(8).padStart(6, "0") + "\0 ", 148, 8)
  const pad = Buffer.alloc((512 - (content.length % 512)) % 512)
  return Buffer.concat([header, content, pad, Buffer.alloc(1024)])
}
