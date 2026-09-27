/**
 * The learner's sandbox: one privileged Docker-in-Docker container with its own Docker
 * daemon. Everything the learner creates lives inside it, so resetting or removing it
 * cleans up completely and nothing touches the containers on the learner's machine.
 */
import crypto from "node:crypto"
import { EventEmitter } from "node:events"
import net from "node:net"
import path from "node:path"
import { StringDecoder } from "node:string_decoder"
import type { Duplex } from "node:stream"

import type { ExecResult, SandboxInfo } from "../src/learn/engine/protocol"
import { Docker, DockerError, demux, tarFile } from "./docker"

export const LABEL = "dev.switchyard"

export interface SandboxOptions {
  /** Docker-in-Docker base image */
  baseImage: string
  /** repository for the prepared image (tag is the recipe hash) */
  imageRepo: string
  name: string
  memoryMb: number
  cpus: number
  /** sandbox ports to publish on the learner's 127.0.0.1 (same number) */
  ports: number[]
}

const PROFILE = String.raw`
# Switchyard sandbox shell setup
export PS1='\[\e[1;32m\]learner@sandbox\[\e[0m\]:\[\e[1;34m\]\w\[\e[0m\]\$ '
export HISTFILE=/root/.bash_history
alias ll='ls -la'
if [ -n "$BASH_VERSION" ] && [ -f /usr/share/bash-completion/bash_completion ]; then . /usr/share/bash-completion/bash_completion; fi
if [ -z "$SWITCHYARD_MOTD" ]; then
  export SWITCHYARD_MOTD=1
  printf '\033[2mSwitchyard sandbox: a private Docker host. Nothing here touches your machine.\n'
  printf 'Your files go in /root/lab. Reset the sandbox from the app at any time.\033[0m\n\n'
fi
`

/** what the prepared image adds on top of docker:dind */
const RECIPE = [
  "set -e",
  "apk add --no-cache bash bash-completion curl jq tree nano less ncurses >/dev/null",
  "mkdir -p /root/lab /usr/share/bash-completion/completions",
  "docker completion bash > /usr/share/bash-completion/completions/docker 2>/dev/null || true",
].join("\n")

const SOFT_RESET = [
  "docker ps -aq | xargs -r docker rm -f >/dev/null 2>&1",
  "docker network prune -f >/dev/null 2>&1",
  "docker volume ls -q | xargs -r docker volume rm -f >/dev/null 2>&1",
  "docker builder prune -af >/dev/null 2>&1",
  "docker image prune -f >/dev/null 2>&1",
  "find /root/lab -mindepth 1 -delete 2>/dev/null",
  "mkdir -p /root/lab",
  "true",
].join("; ")

const SHELL = ["sh", "-c", "cd /root; if command -v bash >/dev/null; then exec bash -l; else exec sh -l; fi"]

function portFree(port: number) {
  return new Promise<boolean>((resolve) => {
    const s = net.createServer()
    s.once("error", () => resolve(false))
    s.once("listening", () => s.close(() => resolve(true)))
    s.listen(port, "127.0.0.1")
  })
}

export interface Shell extends EventEmitter {
  write(data: string): void
  resize(cols: number, rows: number): void
  close(): void
}

export class Sandbox extends EventEmitter {
  info: SandboxInfo = { phase: "stopped", ports: [] }
  private id: string | null = null
  private starting: Promise<void> | null = null
  private image: string | null = null
  private shells = new Set<Shell>()

  constructor(
    private docker: Docker,
    private opts: SandboxOptions,
    private log: (line: string) => void,
  ) {
    super()
  }

  private set(patch: Partial<SandboxInfo>) {
    this.info = { ...this.info, ...patch }
    this.emit("info", this.info)
  }

  get recipeTag() {
    return crypto.createHash("sha256").update(this.opts.baseImage + RECIPE).digest("hex").slice(0, 12)
  }

  /** remove sandboxes left behind by earlier runs */
  async removeStale() {
    const filters = encodeURIComponent(JSON.stringify({ label: [`${LABEL}`] }))
    const list = (await this.docker.json<{ Id: string; Names: string[] }[]>("GET", `/containers/json?all=1&filters=${filters}`)) ?? []
    for (const c of list) {
      this.log(`Removing leftover ${c.Names[0]?.replace(/^\//, "") ?? c.Id.slice(0, 12)}`)
      await this.docker.buffer("DELETE", `/containers/${c.Id}?force=1&v=1`).catch(() => {})
    }
  }

  /** create and start the sandbox if it is not running; safe to call repeatedly */
  ensure(): Promise<void> {
    if (this.info.phase === "ready" && this.id) return Promise.resolve()
    if (!this.starting) {
      this.starting = this.start().finally(() => {
        this.starting = null
      })
    }
    return this.starting
  }

  private async start() {
    try {
      this.set({ phase: "building", message: "Preparing the sandbox image" })
      this.image ??= await this.prepareImage()
      this.set({ phase: "starting", message: "Starting the sandbox" })
      await this.create()
      await this.waitReady()
    } catch (e) {
      await this.removeContainer()
      this.set({ phase: "error", message: (e as Error).message })
      throw e
    }
  }

  private async prepareImage() {
    const tag = `${this.opts.imageRepo}:${this.recipeTag}`
    const have = await this.docker.json("GET", `/images/${encodeURIComponent(tag)}/json`).catch(() => null)
    if (have) return tag

    const [repo, baseTag = "latest"] = this.opts.baseImage.split(/:(?=[^/:]+$)/)
    const haveBase = await this.docker.json("GET", `/images/${encodeURIComponent(this.opts.baseImage)}/json`).catch(() => null)
    if (!haveBase) await this.pullBase(repo, baseTag)

    this.log("Installing shell tools into the sandbox image")
    const base = (await this.docker.json<{ Config: { Env?: string[]; Entrypoint?: string[]; Cmd?: string[]; Volumes?: Record<string, object> } }>(
      "GET",
      `/images/${encodeURIComponent(this.opts.baseImage)}/json`,
    ))!
    const tmp = (await this.docker.json<{ Id: string }>("POST", `/containers/create`, {
      body: { Image: this.opts.baseImage, Entrypoint: ["sh", "-c"], Cmd: [RECIPE], Labels: { [LABEL]: "builder" } },
    }))!
    try {
      await this.docker.buffer("POST", `/containers/${tmp.Id}/start`)
      const wait = (await this.docker.json<{ StatusCode: number }>("POST", `/containers/${tmp.Id}/wait`, { timeoutMs: 300_000 }))!
      if (wait.StatusCode !== 0) {
        const logs = demux(await this.docker.buffer("GET", `/containers/${tmp.Id}/logs?stdout=1&stderr=1&tail=20`))
        this.log(`Could not install the extra tools (exit ${wait.StatusCode}); using ${this.opts.baseImage} as is.`)
        for (const l of (logs.stdout + logs.stderr).trim().split("\n").slice(-5)) this.log(`  ${l}`)
        return this.opts.baseImage
      }
      const env = (base.Config.Env ?? []).filter((e) => !e.startsWith("DOCKER_TLS_CERTDIR="))
      await this.docker.buffer(
        "POST",
        `/commit?container=${tmp.Id}&repo=${encodeURIComponent(this.opts.imageRepo)}&tag=${this.recipeTag}&comment=${encodeURIComponent("switchyard sandbox")}`,
        {
          body: {
            Entrypoint: base.Config.Entrypoint ?? ["dockerd-entrypoint.sh"],
            Cmd: base.Config.Cmd ?? [],
            Env: [...env, "DOCKER_TLS_CERTDIR="],
            WorkingDir: "/root",
            Volumes: base.Config.Volumes ?? { "/var/lib/docker": {} },
            Labels: { [LABEL]: "image" },
          },
        },
      )
      this.log(`Built ${tag}`)
      return tag
    } finally {
      await this.docker.buffer("DELETE", `/containers/${tmp.Id}?force=1&v=1`).catch(() => {})
    }
  }

  private async pullBase(repo: string, tag: string) {
    this.log(`Pulling ${this.opts.baseImage} (first run only)`)
    let lastStatus = ""
    await this.docker.progress("POST", `/images/create?fromImage=${encodeURIComponent(repo)}&tag=${encodeURIComponent(tag)}`, {}, (o) => {
      const s = String(o.status ?? "")
      if (s && s !== lastStatus && !o.progressDetail) this.log(s)
      lastStatus = s
    })
  }

  private async create() {
    const ports: number[] = []
    for (const p of this.opts.ports) {
      if (await portFree(p)) ports.push(p)
      else this.log(`Port ${p} is busy on this machine; it will not be published from the sandbox`)
    }
    const body = {
      Image: this.image,
      Hostname: "sandbox",
      Labels: { [LABEL]: "sandbox" },
      Env: ["DOCKER_TLS_CERTDIR="],
      // only the unix socket: no TCP listener inside the sandbox
      Cmd: ["dockerd", "--host=unix:///var/run/docker.sock"],
      ExposedPorts: Object.fromEntries(ports.map((p) => [`${p}/tcp`, {}])),
      HostConfig: {
        Privileged: true,
        Memory: this.opts.memoryMb * 1024 * 1024,
        MemorySwap: this.opts.memoryMb * 1024 * 1024 * 2,
        NanoCpus: Math.round(this.opts.cpus * 1e9),
        PidsLimit: 4096,
        PortBindings: Object.fromEntries(ports.map((p) => [`${p}/tcp`, [{ HostIp: "127.0.0.1", HostPort: String(p) }]])),
      },
    }
    const created = (await this.docker.json<{ Id: string }>("POST", `/containers/create?name=${encodeURIComponent(this.opts.name)}`, { body }))!
    this.id = created.Id
    await this.docker.buffer("POST", `/containers/${this.id}/start`)
    this.set({ container: this.opts.name, image: this.image ?? undefined, ports, startedAt: Date.now() })
  }

  private async waitReady() {
    const until = Date.now() + 90_000
    while (Date.now() < until) {
      const r = await this.execRaw(["docker", "info", "--format", "{{.ServerVersion}}"], 10_000).catch(() => null)
      if (r && r.code === 0) {
        await this.execRaw(["mkdir", "-p", "/root/lab", "/etc/profile.d"], 5000)
        await this.put("/etc/profile.d/switchyard.sh", PROFILE)
        this.set({ phase: "ready", message: undefined, engine: r.stdout.trim() })
        this.log(`Sandbox ready (Docker ${r.stdout.trim()} inside)`)
        return
      }
      const state = await this.docker.json<{ State: { Running: boolean; ExitCode: number } }>("GET", `/containers/${this.id}/json`)
      if (!state?.State.Running) {
        const logs = demux(await this.docker.buffer("GET", `/containers/${this.id}/logs?stdout=1&stderr=1&tail=15`))
        throw new Error(`The sandbox stopped while starting (exit ${state?.State.ExitCode}). ${(logs.stderr || logs.stdout).trim().split("\n").slice(-3).join(" ")}`)
      }
      await new Promise((r) => setTimeout(r, 500))
    }
    throw new Error("The Docker daemon inside the sandbox did not start within 90 s.")
  }

  private async execRaw(cmd: string[], timeoutMs: number): Promise<ExecResult> {
    if (!this.id) throw new Error("The sandbox is not running.")
    const secs = Math.max(1, Math.ceil(timeoutMs / 1000))
    const ex = (await this.docker.json<{ Id: string }>("POST", `/containers/${this.id}/exec`, {
      body: { AttachStdout: true, AttachStderr: true, Tty: false, WorkingDir: "/root", Env: ["HOME=/root"], Cmd: ["timeout", "-s", "KILL", String(secs), ...cmd] },
    }))!
    const started = Date.now()
    const raw = await this.docker.buffer("POST", `/exec/${ex.Id}/start`, { body: { Detach: false, Tty: false }, timeoutMs: timeoutMs + 5000 })
    const info = (await this.docker.json<{ ExitCode: number }>("GET", `/exec/${ex.Id}/json`))!
    const { stdout, stderr } = demux(raw)
    const timedOut = info.ExitCode === 137 && Date.now() - started >= secs * 1000 - 50
    return { code: info.ExitCode, stdout, stderr, timedOut }
  }

  /** run a shell command inside the sandbox (checks, setup scripts) */
  async exec(cmd: string, timeoutMs = 30_000) {
    await this.ensure()
    return this.execRaw(["sh", "-c", cmd], Math.min(timeoutMs, 300_000))
  }

  /** write a file inside the sandbox, creating its folder */
  async write(file: string, content: string, mode = 0o644) {
    await this.ensure()
    await this.put(file, content, mode)
  }

  private async put(file: string, content: string, mode = 0o644) {
    if (!file.startsWith("/")) throw new Error("Path must be absolute")
    const dir = path.posix.dirname(file)
    await this.execRaw(["mkdir", "-p", dir], 10_000)
    await this.docker.buffer("PUT", `/containers/${this.id}/archive?path=${encodeURIComponent(dir)}`, {
      raw: tarFile(path.posix.basename(file), Buffer.from(content), mode),
      contentType: "application/x-tar",
    })
  }

  /**
   * soft: remove every container, network, volume and build cache inside the sandbox and
   * empty /root/lab, keeping pulled images. hard: throw the sandbox away and start fresh.
   */
  async reset(mode: "soft" | "hard") {
    if (mode === "soft" && this.info.phase === "ready") {
      this.set({ phase: "resetting", message: "Removing containers, networks and volumes" })
      try {
        await this.execRaw(["sh", "-c", SOFT_RESET], 120_000)
      } finally {
        this.set({ phase: "ready", message: undefined })
      }
      this.log("Sandbox reset: containers, networks, volumes and /root/lab cleared")
      return
    }
    this.set({ phase: "resetting", message: "Recreating the sandbox" })
    await this.destroy()
    await this.ensure()
    this.log("Sandbox recreated from scratch")
  }

  private async removeContainer() {
    for (const s of this.shells) s.close()
    this.shells.clear()
    if (!this.id) return
    const id = this.id
    this.id = null
    await this.docker.buffer("DELETE", `/containers/${id}?force=1&v=1`).catch((e: DockerError) => {
      if (e.status !== 404) this.log(`Could not remove the sandbox: ${e.message}`)
    })
  }

  async destroy() {
    await this.starting?.catch(() => {})
    await this.removeContainer()
    this.set({ phase: "stopped", message: undefined, ports: [], engine: undefined, startedAt: undefined })
  }

  /** interactive shell with a TTY */
  async openShell(cols: number, rows: number): Promise<Shell> {
    await this.ensure()
    // every process started from this shell inherits the session id, so closing the
    // shell can also stop whatever is still running in it (docker logs -f, a foreground run…)
    const session = crypto.randomBytes(6).toString("hex")
    const ex = (await this.docker.json<{ Id: string }>("POST", `/containers/${this.id}/exec`, {
      body: {
        AttachStdin: true,
        AttachStdout: true,
        AttachStderr: true,
        Tty: true,
        WorkingDir: "/root",
        Env: ["TERM=xterm-256color", "LANG=C.UTF-8", "HOME=/root", `SWITCHYARD_SESSION=${session}`],
        Cmd: SHELL,
      },
    }))!
    const sock: Duplex = await this.docker.hijack(`/exec/${ex.Id}/start`, { Detach: false, Tty: true, ConsoleSize: [rows, cols] })
    const shell = new EventEmitter() as Shell
    const dec = new StringDecoder("utf8")
    let closed = false
    sock.on("data", (b: Buffer) => shell.emit("data", dec.write(b)))
    const finish = async () => {
      if (closed) return
      closed = true
      this.shells.delete(shell)
      const info = await this.docker.json<{ ExitCode: number | null }>("GET", `/exec/${ex.Id}/json`).catch(() => null)
      shell.emit("exit", info?.ExitCode ?? 0)
    }
    sock.on("end", finish)
    sock.on("close", finish)
    sock.on("error", finish)
    shell.write = (d) => {
      if (!closed) sock.write(d)
    }
    shell.resize = (c, r) => {
      if (closed) return
      this.docker.buffer("POST", `/exec/${ex.Id}/resize?h=${Math.max(1, r)}&w=${Math.max(1, c)}`).catch(() => {})
    }
    shell.close = () => {
      if (closed) return
      sock.end()
      sock.destroy()
      const kill = `for p in /proc/[0-9]*; do grep -q 'SWITCHYARD_SESSION=${session}' "$p/environ" 2>/dev/null && kill -HUP "\${p#/proc/}" 2>/dev/null; done; true`
      if (this.id) this.execRaw(["sh", "-c", kill], 10_000).catch(() => {})
    }
    this.shells.add(shell)
    return shell
  }
}
