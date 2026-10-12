/**
 * A small Docker Engine API client over the local socket. No dependencies: Bun's fetch
 * with a unix socket for requests, and a hand-written upgrade on Bun.connect for
 * interactive exec, whose TTY stream fetch cannot carry.
 */
import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import type { Socket, SocketHandler } from "bun"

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
  if (process.platform === "win32" || env?.startsWith("npipe://")) throw new Error("Windows named pipes are not supported. Run the runner inside WSL 2.")
  if (env) {
    if (env.startsWith("unix://")) return { socketPath: env.slice("unix://".length) }
    if (env.startsWith("tcp://")) {
      const u = new URL(env.replace(/^tcp:/, "http:"))
      return { host: u.hostname, port: Number(u.port || 2375) }
    }
  }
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
  raw?: Uint8Array
  contentType?: string
  timeoutMs?: number
}

/** a hijacked exec connection carrying the raw TTY stream */
export interface RawStream {
  write(data: string | Uint8Array): void
  end(): void
  onData(cb: (chunk: Uint8Array) => void): void
  onClose(cb: () => void): void
}

/** find the end of an HTTP response head; null until "\r\n\r\n" has arrived */
export function parseUpgradeHead(buf: Uint8Array): { status: number; headerEnd: number; head: string } | null {
  for (let i = 0; i + 3 < buf.length; i++) {
    if (buf[i] !== 13 || buf[i + 1] !== 10 || buf[i + 2] !== 13 || buf[i + 3] !== 10) continue
    const head = new TextDecoder().decode(buf.subarray(0, i))
    const status = Number(/^HTTP\/1\.[01] (\d{3})/.exec(head)?.[1] ?? 0)
    return { status, headerEnd: i + 4, head }
  }
  return null
}

/** the complete body of a non-upgraded answer, or null while more is expected */
export function responseBody(head: string, body: Uint8Array): string | null {
  const text = new TextDecoder().decode(body)
  if (/^transfer-encoding:\s*chunked/im.test(head)) {
    let out = ""
    let rest = text
    for (;;) {
      const nl = rest.indexOf("\r\n")
      if (nl < 0) return null
      const size = Number.parseInt(rest.slice(0, nl), 16)
      if (Number.isNaN(size)) return out
      if (size === 0) return out
      if (rest.length < nl + 2 + size + 2) return null
      out += rest.slice(nl + 2, nl + 2 + size)
      rest = rest.slice(nl + 2 + size + 2)
    }
  }
  const length = Number(/^content-length:\s*(\d+)/im.exec(head)?.[1] ?? 0)
  return body.length >= length ? text.slice(0, length) : null
}

/** Docker's JSON {message}, or the plain text, or the status */
export function errorMessage(status: number, body: string): string {
  const text = body.trim()
  try {
    const m = (JSON.parse(text) as { message?: string }).message
    if (m) return m.trim()
  } catch {
    /* plain text error */
  }
  return text || `Docker answered ${status}`
}

export class Docker {
  private target = resolveTarget()
  private prefix = ""

  describe() {
    return this.target.socketPath ?? `tcp://${this.target.host}:${this.target.port}`
  }

  private get base() {
    return this.target.socketPath ? "http://docker" : `http://${this.target.host}:${this.target.port}`
  }

  /** pin the API version to what the daemon speaks */
  async negotiate() {
    const v = await this.json<{ ApiVersion: string; Version: string }>("GET", "/version")
    this.prefix = `/v${v.ApiVersion}`
    return v
  }

  /** send a request; throws DockerError on a 4xx or 5xx answer */
  async request(method: string, p: string, opts: RequestOpts = {}): Promise<Response> {
    const body = opts.raw ?? (opts.body === undefined ? undefined : JSON.stringify(opts.body))
    const headers: Record<string, string> = {}
    if (body !== undefined) headers["Content-Type"] = opts.contentType ?? "application/json"
    let res: Response
    try {
      res = await fetch(this.base + this.prefix + p, {
        method,
        headers,
        body,
        unix: this.target.socketPath,
        signal: opts.timeoutMs ? AbortSignal.timeout(opts.timeoutMs) : undefined,
        // Bun drops a response that sends nothing for 5 minutes, as /wait does until the container
        // exits; with a deadline of the caller's own, that one applies instead
        timeout: opts.timeoutMs ? false : undefined,
      } as RequestInit)
    } catch (e) {
      if ((e as Error).name === "TimeoutError") throw new Error("Docker API request timed out")
      throw e
    }
    if (res.status >= 400) throw new DockerError(res.status, errorMessage(res.status, await res.text()))
    return res
  }

  async buffer(method: string, p: string, opts: RequestOpts = {}): Promise<Buffer> {
    const res = await this.request(method, p, opts)
    return Buffer.from(await res.arrayBuffer())
  }

  /** a JSON answer; every endpoint called this way sends one */
  async json<T = unknown>(method: string, p: string, opts: RequestOpts = {}): Promise<T> {
    const b = await this.buffer(method, p, opts)
    if (!b.length) throw new Error(`Docker sent an empty answer to ${method} ${p}`)
    return JSON.parse(b.toString()) as T
  }

  /** read a newline-delimited JSON progress stream (pull, build, commit…) */
  async progress(method: string, p: string, opts: RequestOpts, onLine: (o: Record<string, unknown>) => void) {
    const res = await this.request(method, p, opts)
    if (!res.body) return
    let rest = ""
    for await (const chunk of res.body.pipeThrough(new TextDecoderStream())) {
      rest += chunk
      let i = rest.indexOf("\n")
      while (i >= 0) {
        const line = rest.slice(0, i).trim()
        rest = rest.slice(i + 1)
        i = rest.indexOf("\n")
        if (!line) continue
        const o = JSON.parse(line) as Record<string, unknown>
        if (o.error) throw new DockerError(500, String(o.error))
        onLine(o)
      }
    }
  }

  /** POST with Upgrade: tcp and hand back the raw bidirectional stream */
  hijack(p: string, body: unknown): Promise<RawStream> {
    const payload = JSON.stringify(body)
    const req = [
      `POST ${this.prefix}${p} HTTP/1.1`,
      "Host: docker",
      "Content-Type: application/json",
      `Content-Length: ${Buffer.byteLength(payload)}`,
      "Connection: Upgrade",
      "Upgrade: tcp",
      "",
      payload,
    ].join("\r\n")
    return new Promise((resolve, reject) => {
      let buf: Uint8Array = new Uint8Array(0)
      let head: { status: number; headerEnd: number; head: string } | null = null
      let stream: ReturnType<typeof rawStream> | null = null
      let settled = false
      // a non-101 answer: reject with Docker's message once its body is complete
      const fail = (s: Socket<undefined>) => {
        if (settled) return
        settled = true
        const text = head ? (responseBody(head.head, buf.subarray(head.headerEnd)) ?? "") : ""
        reject(head ? new DockerError(head.status || 500, errorMessage(head.status, text)) : new Error("Docker closed the exec connection before upgrading"))
        s.end()
      }
      const socket: SocketHandler<undefined> = {
        open: (s) => void s.write(req),
        data: (s, chunk) => {
          if (stream) return stream.emit(new Uint8Array(chunk))
          buf = Buffer.concat([buf, chunk])
          head ??= parseUpgradeHead(buf)
          if (!head) return
          if (head.status !== 101) {
            if (responseBody(head.head, buf.subarray(head.headerEnd)) !== null) fail(s)
            return
          }
          settled = true
          stream = rawStream(s)
          resolve(stream)
          if (head.headerEnd < buf.length) stream.emit(buf.slice(head.headerEnd))
        },
        close: (s) => (stream ? stream.closed() : fail(s)),
        error: (s, e) => {
          if (stream) return stream.closed()
          if (!head && !settled) {
            settled = true
            return reject(e)
          }
          fail(s)
        },
      }
      const { socketPath, host = "127.0.0.1", port = 2375 } = this.target
      ;(socketPath ? Bun.connect({ unix: socketPath, socket }) : Bun.connect({ hostname: host, port, socket })).catch(reject)
    })
  }
}

/** the RawStream side of an upgraded socket; buffers output until someone listens */
function rawStream(s: Socket<undefined>) {
  const dataCbs: ((b: Uint8Array) => void)[] = []
  const closeCbs: (() => void)[] = []
  let pending: Uint8Array[] = []
  let closed = false
  return {
    write: (d: string | Uint8Array) => void (!closed && s.write(d)),
    end: () => s.end(),
    onData: (cb: (b: Uint8Array) => void) => {
      dataCbs.push(cb)
      for (const b of pending) cb(b)
      pending = []
    },
    onClose: (cb: () => void) => void closeCbs.push(cb),
    emit: (b: Uint8Array) => {
      if (dataCbs.length) for (const cb of dataCbs) cb(b)
      else pending.push(b)
    },
    closed: () => {
      if (closed) return
      closed = true
      for (const cb of closeCbs) cb()
    },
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

/**
 * Demultiplexes Docker's stream framing a chunk at a time, for a followed log.
 *
 * `demux` needs the whole buffer at once. A followed stream arrives in pieces that can split a
 * frame header, its payload or a line, so this holds the remainder back until the rest turns up
 * and hands out only the lines that are complete.
 */
export function streamDemux() {
  const MAX_LINE = 4096
  let buf = Buffer.alloc(0)
  let partial = ""
  const lines = (text: string) => text.split("\n").map((l) => l.replace(/\r/g, "").trimEnd())
  return {
    push(chunk: Uint8Array): string[] {
      buf = Buffer.concat([buf, Buffer.from(chunk)])
      let i = 0
      let text = ""
      while (i + 8 <= buf.length) {
        const size = buf.readUInt32BE(i + 4)
        if (i + 8 + size > buf.length) break
        text += buf.subarray(i + 8, i + 8 + size).toString()
        i += 8 + size
      }
      buf = buf.subarray(i)
      if (!text) return []
      const parts = lines(partial + text)
      partial = parts.pop() ?? ""
      // A writer that advances with \r alone, as a progress bar does, sends no newline at all, so
      // the pending line would grow for as long as it runs. Hand it over at a sane width instead.
      if (partial.length > MAX_LINE) {
        parts.push(partial)
        partial = ""
      }
      return parts.filter(Boolean)
    },
    /** whatever is left when the stream ends */
    rest(): string[] {
      const last = partial.replace(/\r/g, "").trimEnd()
      partial = ""
      return last ? [last] : []
    },
  }
}

export interface TarEntry {
  /** relative path inside the archive, with "/" separators */
  name: string
  content: Uint8Array
  mode?: number
}

function tarHeader(name: string, size: number, mode: number, mtime: number) {
  if (Buffer.byteLength(name) > 100) throw new Error(`tar entry name too long: ${name}`)
  const header = Buffer.alloc(512)
  const put = (s: string, off: number, len: number) => header.write(s, off, Math.min(len, Buffer.byteLength(s)), "utf8")
  const oct = (n: number, len: number) => `${n.toString(8).padStart(len - 1, "0")}\0`
  put(name, 0, 100)
  put(oct(mode, 8), 100, 8)
  put(oct(0, 8), 108, 8)
  put(oct(0, 8), 116, 8)
  put(oct(size, 12), 124, 12)
  put(oct(mtime, 12), 136, 12)
  put("        ", 148, 8)
  put("0", 156, 1)
  put("ustar\0", 257, 6)
  put("00", 263, 2)
  put("root", 265, 32)
  put("root", 297, 32)
  let sum = 0
  for (const b of header) sum += b
  put(`${sum.toString(8).padStart(6, "0")}\0 `, 148, 8)
  return header
}

/** a tar archive of regular files, for PUT /containers/{id}/archive; folders are implied */
export function tarFiles(files: TarEntry[]): Buffer {
  const mtime = Math.floor(Date.now() / 1000)
  const parts: Buffer[] = []
  for (const f of files) {
    parts.push(tarHeader(f.name, f.content.length, f.mode ?? 0o644, mtime), Buffer.from(f.content), Buffer.alloc((512 - (f.content.length % 512)) % 512))
  }
  parts.push(Buffer.alloc(1024))
  return Buffer.concat(parts)
}

/** the reference the engine finds an image by: a tag beside a digest is dropped, since the digest decides */
export const imageRef = (ref: string) => (ref.includes("@") ? ref.replace(/:[^/:@]+@/, "@") : ref)

/** `fromImage` and `tag` for POST /images/create: a digest goes in `tag` */
export function pullParams(ref: string): { fromImage: string; tag: string } {
  const r = imageRef(ref)
  const at = r.indexOf("@")
  if (at >= 0) return { fromImage: r.slice(0, at), tag: r.slice(at + 1) }
  const m = /^(.*):([^/:]+)$/.exec(r)
  return m ? { fromImage: m[1], tag: m[2] } : { fromImage: r, tag: "latest" }
}

/** an image's name for the log, without its digest: ubuntu:26.04 */
export const refName = (ref: string) => ref.split("@")[0]
