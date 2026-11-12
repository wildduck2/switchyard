/**
 * The learner's sandbox: one to nine node containers from a profile in sandboxes/, on a
 * private network of their own. Everything the learner creates lives inside the nodes,
 * so resetting or removing them cleans up completely and nothing touches the containers
 * on the learner's machine.
 */
import crypto from "node:crypto"
import { EventEmitter } from "node:events"
import path from "node:path"

import type { Profile } from "@switchyard/kit/profile"
import type { AddonStatus, ErrorCode, ExecResult, NodeInfo, ProfileInfo, SandboxInfo, SandboxPhase, SandboxReq, SetupStep } from "@switchyard/kit/protocol"
import { MAX_EXEC_MS, STOPPED } from "@switchyard/kit/protocol"
import { type Account, accountEnv, accountOf, ownerOf, ROOT, WRITE_SCRIPT } from "./accounts"
import { ADDON_CACHE, addonEnv, cacheSweep, installScript, type LoadedAddon } from "./addons"
import { isLoopback } from "./address"
import { type Docker, DockerError, demux, imageRef, pullParams, type RawStream, refName, streamDemux, tarFiles } from "./docker"
import { editorHostPort, newEditorToken, portFree } from "./editor"
import { imageTag, type LoadedProfile, type ProfileFile } from "./profiles"
import { dropUnknown, memoryStore, type Wanted, type WantedStore } from "./settings"
import { type Level, snapshotOf, snapshotTag } from "./snapshots"
import { BUILD_CACHE, type Stage, stagesOf } from "./stages"

export const LABEL = "dev.switchyard"

/**
 * The Docker Hub cache for profiles with `mirror: true`. The registry image comes from
 * GitHub's registry so starting the cache never spends Docker Hub's pull limit, and the
 * cache lives in a volume that outlasts every sandbox. The image is pinned by its digest, so a
 * start never pulls a newer one.
 */
export const MIRROR = {
  image: "ghcr.io/distribution/distribution:3@sha256:d106962e6fe3fa69c178cec77eeeee5edb626b8df6535b7bd6b95e658a0a5ca9",
  volume: "switchyard-mirror",
  alias: "mirror",
}

export class SandboxError extends Error {
  constructor(
    message: string,
    public code?: ErrorCode,
  ) {
    super(message)
    this.name = "SandboxError"
  }
}

/** runner flags that override the profile's defaults */
export interface Overrides {
  memory?: number
  cpus?: number
  ports?: number[]
  /** the address node 1's ports are published on: the runner's own (default 127.0.0.1) */
  host?: string
}

export interface Shell {
  write(d: string): void
  resize(cols: number, rows: number): void
  close(): void
  onData(cb: (d: string) => void): void
  onExit(cb: (code: number) => void): void
}

interface Active {
  lp: LoadedProfile
  image: string
  /** the add-ons in the image the nodes start from, in name order */
  addons: string[]
  network: string
  /** the Docker Hub cache container, when the profile has one and it started */
  mirror?: string
  memory: number
  cpus: number
  /** node 1 ports actually published */
  ports: number[]
  /** VS Code in node 1: its port on 127.0.0.1 and its token */
  editor?: { port: number; token: string }
  startedAt: number
}

const quote = (s: string) => `'${s.replace(/'/g, `'\\''`)}'`
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))

/**
 * what a terminal runs in a node, in the account's home: the shell a lesson names when the node has it
 * and /etc/shells lists it, else the profile's shell, or sh when that is missing too
 */
export function startCommand(p: Profile, home: string, shell?: string): string {
  const named = shell ? `s=$(command -v ${quote(shell)}); if [ -n "$s" ] && grep -qxF "$s" /etc/shells; then exec "$s" -l; fi; ` : ""
  return `cd ${quote(home)}; ${named}if command -v ${quote(p.shell[0])} >/dev/null 2>&1; then exec ${p.shell.map(quote).join(" ")}; else exec sh -l; fi`
}

/** the exec that opens a terminal: a TTY, as the account, in its home, with what a login sets */
export function shellExec(p: Profile, a: Account, session: string, shell?: string) {
  return {
    AttachStdin: true,
    AttachStdout: true,
    AttachStderr: true,
    Tty: true,
    User: a.user,
    WorkingDir: a.home,
    Env: ["TERM=xterm-256color", "LANG=C.UTF-8", ...accountEnv(a), `SWITCHYARD_SESSION=${session}`],
    Cmd: ["sh", "-c", startCommand(p, a.home, shell)],
  }
}

/**
 * what a start must do before its nodes can run: the base image to pull, if any; the stages of
 * the profile's image to build, none when it is there; the add-on levels to build on it; and the
 * add-ons the image will hold
 */
type ImagePlan = { pull: string | null; stages: Stage[]; levels: Level[]; names: string[] }

/** a build container's recipe: the image below, what runs with which cache, and the image it becomes */
interface BuildSpec {
  from: string
  tag: string
  /** the add-ons the image holds */
  names: readonly string[]
  script: string
  env: string[]
  cache: { volume: string; path: string }
  files: ProfileFile[]
  /** a stage of the profile's image below its last: an image only builds start from */
  stage?: boolean
}

export class Sandbox extends EventEmitter {
  info: SandboxInfo = STOPPED
  private active: Active | null = null
  private nodes = new Map<number, { id: string; name: string }>()
  private nodeInfo = new Map<number, NodeInfo>()
  private status: { phase?: SandboxPhase; message?: string } = {}
  /** the stages of the start in progress or the last one */
  private setup: SetupStep[] = []
  /** the last sandbox asked for, its add-ons included: a recreate starts it again with those alone */
  private lastReq: SandboxReq | null = null
  private shells = new Set<Shell>()
  /** ensure, reset and destroy run one at a time; this never rejects */
  private queue: Promise<unknown> = Promise.resolve()
  /** the add-ons the learner wants on, per profile, as settings.json keeps them */
  private wantedSet: Wanted
  /** the add-ons each node has: those its image had, and those installed in it since */
  private installed = new Map<number, Set<string>>()
  /** what each add-on's ready check printed */
  private versions = new Map<string, string>()
  /** why an add-on's last install failed, until a lesson asks for it again */
  private failed = new Map<string, string>()
  /** the add-on going on or coming off a node now */
  private busy: { name: string; node: number; removing: boolean } | null = null
  /** add-ons are going on or coming off, which a node's terminal and commands need not wait for */
  private reconciling = false

  constructor(
    private docker: Docker,
    private profiles: Map<string, LoadedProfile>,
    private overrides: Overrides,
    private print: (line: string) => void,
    private store: WantedStore = memoryStore(),
  ) {
    super()
    this.wantedSet = dropUnknown(store.load(), profiles)
  }

  /** a line for the runner's console and, as "log", for the server to send to every page */
  private log = (line: string) => {
    this.print(line)
    this.emit("log", line)
  }

  profilesInfo(): ProfileInfo[] {
    return [...this.profiles.values()].map(({ profile: p, addons }) => ({
      name: p.name,
      title: p.title,
      maxNodes: p.nodes.max,
      addons: addons.map(({ addon: x }) => ({ name: x.name, title: x.title, description: x.description })),
    }))
  }

  /** the add-ons wanted on, per profile */
  wanted(): Wanted {
    return structuredClone(this.wantedSet)
  }

  private serial<T>(fn: () => Promise<T>): Promise<T> {
    const run = this.queue.then(fn)
    this.queue = run.catch(() => {})
    return run
  }

  private publish(status: { phase?: SandboxPhase; message?: string } = this.status) {
    this.status = status
    const nodes = [...this.nodeInfo.values()].sort((a, b) => a.n - b.n)
    const phase = status.phase ?? (!nodes.length ? "stopped" : nodes.every((n) => n.phase === "ready") ? "ready" : "starting")
    const a = this.active
    this.info = {
      phase,
      message: status.message,
      profile: a?.lp.profile.name ?? null,
      memory: a?.memory,
      nodes,
      ports: a?.ports ?? [],
      editor: a?.editor,
      startedAt: a?.startedAt,
      // copies: a stage changes after it is sent
      setup: this.setup.length ? this.setup.map((s) => ({ ...s })) : undefined,
      addons: this.addonInfo(),
    }
    this.emit("info", this.info)
  }

  /** finish the active stage and start `id`'s, and say so as the sandbox's phase and message */
  private stage(id: string, phase: SandboxPhase) {
    const next = this.setup.find((s) => s.id === id)
    if (!next || next.state === "active") return
    const now = Date.now()
    for (const s of this.setup) if (s.state === "active") Object.assign(s, { state: "done", endedAt: now })
    Object.assign(next, { state: "active", startedAt: now })
    this.publish({ phase, message: next.label })
  }

  /** the start ended: its active stage is done, or failed */
  private endStages(failed = false) {
    const now = Date.now()
    for (const s of this.setup) if (s.state === "active") Object.assign(s, { state: failed ? "failed" : "done", endedAt: now })
  }

  /** remove nodes, builders, caches and networks left behind by earlier runs, and the images no start needs */
  async removeStale() {
    const filters = encodeURIComponent(JSON.stringify({ label: [LABEL] }))
    const list = await this.docker.json<{ Id: string; Names: string[] }[]>("GET", `/containers/json?all=1&filters=${filters}`)
    for (const c of list) {
      this.log(`Removing leftover ${c.Names[0]?.replace(/^\//, "") ?? c.Id.slice(0, 12)}`)
      await this.docker.buffer("DELETE", `/containers/${c.Id}?force=1&v=1`).catch(() => {})
    }
    const nets = await this.docker.json<{ Id: string; Name: string }[]>("GET", `/networks?filters=${filters}`)
    for (const n of nets) {
      this.log(`Removing leftover network ${n.Name}`)
      await this.docker.buffer("DELETE", `/networks/${n.Id}`).catch(() => {})
    }
    await this.sweepImages()
  }

  /**
   * start the profile's nodes, or add nodes to the running sandbox. Asking for a different
   * profile or more memory needs `replace`, because it throws the learner's work away.
   */
  ensure(req: SandboxReq, replace = false): Promise<SandboxInfo> {
    return this.serial(() => this.ensureNow(req, replace))
  }

  private async ensureNow(req: SandboxReq, replace: boolean): Promise<SandboxInfo> {
    const lp = this.checkAddons(req.profile, req.addons ?? [])
    const p = lp.profile
    if (req.nodes > p.nodes.max) throw new SandboxError(`The ${p.title} sandbox has at most ${p.nodes.max} nodes; this needs ${req.nodes}.`, "too-many-nodes")
    const memory = Math.max(req.memory ?? 0, this.overrides.memory ?? p.resources.memory)
    let count = req.nodes
    if (this.active && this.active.lp.profile.name !== p.name) {
      if (!replace) throw new SandboxError(`The running sandbox is ${this.active.lp.profile.title}; this needs ${p.title}.`, "profile-mismatch")
      await this.teardown()
    } else if (this.active && memory > this.active.memory) {
      if (!replace) throw new SandboxError(`This needs ${memory} MiB per node; the running sandbox has ${this.active.memory} MiB.`, "needs-recreate")
      count = Math.max(req.nodes, this.nodes.size)
      await this.teardown()
    }
    this.lastReq = req
    // a lesson's add-ons go on, and stay on: a start never turns one off
    const have = this.wantedSet[p.name] ?? []
    const more = (req.addons ?? []).filter((x) => !have.includes(x))
    if (more.length) {
      for (const x of more) this.failed.delete(x)
      this.setWanted(p.name, [...have, ...more])
    }
    if (this.active && this.nodes.size >= count && this.info.phase === "ready") {
      await this.reconcileNow()
      return this.info
    }

    const fresh = !this.active
    const added: number[] = []
    try {
      const plan = fresh ? await this.planImage(lp, this.wantedSet[p.name] ?? []) : null
      const waiting = (id: string, label: string): SetupStep => ({ id, label, state: "waiting" })
      this.setup = [
        ...(plan?.pull ? [waiting("pull", `Download ${refName(plan.pull)}`)] : []),
        ...(plan?.stages.length ? [waiting(`build:${p.name}`, `Build the ${p.title} image`)] : []),
        ...(plan?.levels ?? []).map(({ addon: { addon: x } }) => waiting(`addon:${x.name}`, `Add ${x.title} to the ${p.title} image`)),
        ...Array.from({ length: Math.max(0, count - this.nodes.size) }, (_, i) => this.nodes.size + 1 + i).map((n) => waiting(`node:${n}`, `Start node ${n}`)),
      ]
      if (plan) {
        const image = await this.prepareImage(lp, plan)
        // the network and the Docker Hub cache are part of starting node 1
        this.stage("node:1", "starting")
        const network = await this.ensureNetwork(p.name)
        const mirror = p.mirror ? await this.startMirror(p.name, network) : undefined
        if (lp.addons.length) await this.docker.json("POST", "/volumes/create", { body: { Name: ADDON_CACHE.volume, Labels: { [LABEL]: "cache" } } })
        // the add-ons that are on get their memory from the start, so none has to raise it
        const on = new Set(this.wantedSet[p.name] ?? [])
        const need = Math.max(memory, ...lp.addons.filter((x) => on.has(x.addon.name)).map((x) => x.addon.memory ?? 0))
        this.active = {
          lp,
          image,
          addons: plan.names,
          network,
          mirror,
          memory: need,
          cpus: this.overrides.cpus ?? p.resources.cpus,
          ports: [],
          startedAt: Date.now(),
        }
      }
      for (let n = this.nodes.size + 1; n <= count; n++) {
        added.push(n)
        this.stage(`node:${n}`, "starting")
        await this.createNode(n)
        await this.waitReady(n)
      }
      // the add-ons' cache outlives them: the folders of ones the repo no longer has go
      const first = this.nodes.get(1)
      if (plan && lp.addons.length && first) {
        const keep = [...this.profiles.values()].flatMap((x) => x.addons.map((y) => y.addon.name))
        await this.execRaw(first.id, cacheSweep(keep), 60_000).catch(() => {})
      }
      this.endStages()
      this.publish({})
    } catch (e) {
      this.endStages(true)
      // a failed first start leaves nothing behind; a failed scale-up keeps the nodes that work, with the add-ons wanted now
      if (fresh) await this.teardown()
      else {
        for (const n of added) await this.removeNode(n)
        await this.reconcileNow().catch(() => {})
      }
      this.publish(fresh ? { phase: "error", message: (e as Error).message } : {})
      throw e
    }
    // after the start, outside it: an add-on that fails to go on leaves the sandbox running
    await this.reconcileNow()
    return this.info
  }

  private profileOf(name: string): LoadedProfile {
    const lp = this.profiles.get(name)
    if (!lp)
      throw new SandboxError(
        `This runner has no "${name}" sandbox. Start it again with "bunx switchyard-runner@latest" to get the current profiles.`,
        "unknown-profile",
      )
    return lp
  }

  /** the profile, once every name is one of its add-ons */
  private checkAddons(profile: string, names: readonly string[]): LoadedProfile {
    const lp = this.profileOf(profile)
    for (const n of names)
      if (!lp.addons.some((a) => a.addon.name === n))
        throw new SandboxError(
          `The ${lp.profile.title} sandbox has no "${n}" add-on. Start the runner again with "bunx switchyard-runner@latest" to get the current add-ons.`,
          "unknown-addon",
        )
    return lp
  }

  /** keep the profile's set, in settings.json as well, and tell every page */
  private setWanted(profile: string, names: readonly string[]) {
    this.wantedSet = dropUnknown({ ...this.wantedSet, [profile]: [...names] }, this.profiles)
    try {
      this.store.save(this.wantedSet)
    } catch (e) {
      // the set holds until the runner stops
      this.log(`Could not save the sandbox's add-ons: ${(e as Error).message}`)
    }
    this.emit("wanted", this.wanted())
    this.publish()
  }

  /**
   * The add-ons the profile should have on. Every page hears the set at once; a running sandbox
   * of the profile then gets it, after any start or reset in progress. Answers once the nodes have it.
   */
  async setAddons(profile: string, names: string[]): Promise<SandboxInfo> {
    this.checkAddons(profile, names)
    for (const n of names) this.failed.delete(n)
    this.setWanted(profile, names)
    return this.serial(async () => {
      await this.reconcileNow()
      return this.info
    })
  }

  /**
   * Bring every node to the wanted set, a step at a time: removals first, then installs, by name
   * and then node. The set is read again before each step, so one asked for meanwhile counts from
   * the next step. An install that fails takes its add-on off again; the first failure is thrown
   * once the nodes match the set.
   */
  private async reconcileNow() {
    const a = this.active
    let step = a && this.nextStep(a)
    if (!a || !step) return
    let failure: SandboxError | undefined
    this.reconciling = true
    try {
      for (; step; step = this.nextStep(a)) {
        const { la, n, remove } = step
        if (remove) {
          await this.removeFrom(la, n)
          continue
        }
        try {
          await this.installOn(la, n)
        } catch (e) {
          // no longer wanted: the steps that follow take it off every node that has it
          const err = this.dropAddon(a.lp.profile.name, la, (e as Error).message)
          failure ??= err
        }
      }
    } finally {
      this.reconciling = false
      this.busy = null
      this.publish()
    }
    if (failure) throw failure
  }

  /** an add-on that would not go on: its error is logged and kept as its status, and it is no longer wanted. Returns the error to throw */
  private dropAddon(profile: string, la: LoadedAddon, why: string): SandboxError {
    this.log(why)
    this.failed.set(la.addon.name, why)
    this.setWanted(
      profile,
      (this.wantedSet[profile] ?? []).filter((x) => x !== la.addon.name),
    )
    return new SandboxError(why, "addon-failed")
  }

  /** the next add-on to take off or put on a node, or null when every node has the set */
  private nextStep(a: Active): { la: LoadedAddon; n: number; remove: boolean } | null {
    const want = new Set(this.wantedSet[a.lp.profile.name] ?? [])
    const nodes = [...this.nodes.keys()].sort((x, y) => x - y)
    for (const la of a.lp.addons)
      for (const n of nodes) if (!want.has(la.addon.name) && this.installed.get(n)?.has(la.addon.name)) return { la, n, remove: true }
    for (const la of a.lp.addons)
      for (const n of nodes) if (want.has(la.addon.name) && !this.installed.get(n)?.has(la.addon.name)) return { la, n, remove: false }
    return null
  }

  private mark(n: number, name: string, on: boolean) {
    const set = this.installed.get(n) ?? new Set<string>()
    if (on) set.add(name)
    else set.delete(name)
    this.installed.set(n, set)
  }

  /** an add-on onto one node: the memory it needs, its files, its install with the output in the log, then its ready check */
  private async installOn(la: LoadedAddon, n: number) {
    const id = this.nodes.get(n)?.id
    if (!id) throw new SandboxError(`Node ${n} is not running`)
    const { name, title } = la.addon
    this.busy = { name, node: n, removing: false }
    // marked before it starts, so a failed install's leftovers come off like the rest
    this.mark(n, name, true)
    this.publish()
    this.log(`Installing ${title} on node ${n}`)
    await this.raiseMemory(la.addon.memory)
    if (la.files.length) {
      await this.docker.buffer("PUT", `/containers/${id}/archive?path=/`, { raw: tarFiles(la.files), contentType: "application/x-tar" })
    }
    const r = await this.execStream(id, ["sh", "-ec", installScript(la)], addonEnv(la), 3_600_000)
    if (r.code !== 0) throw new Error(`Installing ${title} on node ${n} failed (exit ${r.code}):\n${r.tail}`)
    const version = await this.waitAddonReady(la, id)
    this.versions.set(name, version)
    this.busy = null
    this.publish()
    this.log(`${title} ready on node ${n} (${version})`)
  }

  /** an add-on off one node: its files, then its remove script. A remove that fails is logged, and the add-on is off */
  private async removeFrom(la: LoadedAddon, n: number) {
    const { name, title } = la.addon
    const id = this.nodes.get(n)?.id
    this.busy = { name, node: n, removing: true }
    this.publish()
    this.log(`Removing ${title} from node ${n}`)
    try {
      if (!id) return
      if (la.files.length) await this.execRaw(id, ["rm", "-f", "--", ...la.files.map((f) => `/${f.name}`)], 30_000)
      const r = await this.execStream(id, ["sh", "-ec", la.addon.remove], addonEnv(la), 1_800_000)
      if (r.code !== 0) this.log(`Removing ${title} from node ${n} finished with exit ${r.code}`)
    } catch (e) {
      this.log(`Could not remove ${title} from node ${n}: ${(e as Error).message}`)
    } finally {
      this.mark(n, name, false)
      this.busy = null
      this.publish()
    }
  }

  /** every node's memory limit up to `need` MiB, live, when it is lower; never down */
  private async raiseMemory(need: number | undefined) {
    const a = this.running
    if (!need || need <= a.memory) return
    for (const { id } of this.nodes.values()) {
      await this.docker.json("POST", `/containers/${id}/update`, { body: { Memory: need * 1024 * 1024, MemorySwap: need * 1024 * 1024 * 2 } })
    }
    a.memory = need
    this.log(`Each node now has ${need} MiB of memory`)
  }

  /** an add-on's ready check until it passes, as a node's own is; what it printed is the add-on's version */
  private async waitAddonReady(la: LoadedAddon, id: string): Promise<string> {
    const { ready, title } = la.addon
    const until = Date.now() + ready.timeout * 1000
    let last = ""
    while (Date.now() < until) {
      const r = await this.execRaw(id, ["sh", "-c", ready.run], 10_000, addonEnv(la)).catch(() => null)
      if (r?.code === 0) return r.stdout.trim()
      last = (r?.stderr || r?.stdout || "").trim().split("\n").slice(-3).join(" ")
      await sleep(500)
    }
    throw new Error(`${title} did not become ready within ${ready.timeout} s.${last ? ` ${last}` : ""}`)
  }

  /**
   * Run a command on a node with its output going to the log a line at a time, as a build's
   * does: an install can download and compile for many minutes. Returns its exit status and its
   * last five lines.
   */
  private async execStream(container: string, cmd: string[], env: string[], timeoutMs: number) {
    const secs = Math.max(1, Math.ceil(timeoutMs / 1000))
    const ex = await this.docker.json<{ Id: string }>("POST", `/containers/${container}/exec`, {
      body: { AttachStdout: true, AttachStderr: true, Tty: false, WorkingDir: "/root", Env: env, Cmd: ["timeout", "-s", "KILL", String(secs), ...cmd] },
    })
    const res = await this.docker.request("POST", `/exec/${ex.Id}/start`, { body: { Detach: false, Tty: false }, timeoutMs: timeoutMs + 5000 })
    const tail: string[] = []
    const line = (l: string) => {
      this.log(l)
      tail.push(l)
      if (tail.length > 5) tail.shift()
    }
    const stream = streamDemux()
    if (res.body) for await (const chunk of res.body as unknown as AsyncIterable<Uint8Array>) for (const l of stream.push(chunk)) line(l)
    for (const l of stream.rest()) line(l)
    const info = await this.docker.json<{ ExitCode: number }>("GET", `/exec/${ex.Id}/json`)
    return { code: info.ExitCode, tail: tail.join("\n") }
  }

  /** each add-on of the sandbox's profile that is wanted, on a node, or failed, and where it is */
  private addonInfo(): AddonStatus[] | undefined {
    const lp = this.active?.lp ?? (this.lastReq ? this.profiles.get(this.lastReq.profile) : undefined)
    if (!lp) return undefined
    const want = new Set(this.wantedSet[lp.profile.name] ?? [])
    const nodes = [...this.nodes.keys()]
    const out: AddonStatus[] = []
    for (const { addon: x } of lp.addons) {
      const on = nodes.filter((n) => this.installed.get(n)?.has(x.name)).length
      const busy = this.busy?.name === x.name ? this.busy : null
      const error = this.failed.get(x.name)
      if (busy) out.push({ name: x.name, state: busy.removing ? "removing" : "installing", node: busy.node })
      else if (want.has(x.name)) {
        const version = this.versions.get(x.name)
        out.push(nodes.length && on === nodes.length ? { name: x.name, state: "ready", ...(version ? { version } : {}) } : { name: x.name, state: "waiting" })
      } else if (on) out.push({ name: x.name, state: "removing" })
      else if (error) out.push({ name: x.name, state: "failed", error })
    }
    return out
  }

  /**
   * Stream a running container's output into the log, a line at a time.
   *
   * Preparing the image installs every tool a profile needs and can run for many minutes on a
   * first start. Without this the app shows one line for the whole of it and nothing to say
   * whether it is working or stuck, so the lines go to the app as they arrive.
   */
  private async follow(id: string) {
    const res = await this.docker.request("GET", `/containers/${id}/logs?stdout=1&stderr=1&follow=1`, { timeoutMs: 3_600_000 })
    if (!res.body) return
    const stream = streamDemux()
    for await (const chunk of res.body as unknown as AsyncIterable<Uint8Array>) {
      for (const line of stream.push(chunk)) this.log(line)
    }
    for (const line of stream.rest()) this.log(line)
  }

  /**
   * What a start of the profile with these add-ons on needs that this machine does not have: the
   * levels above the highest one it has, and when it has none of them and not the profile's image
   * either, the stages of that image above the highest one it has. Only the base image is ever
   * pulled, and only for a build that starts from it.
   */
  private async planImage(lp: LoadedProfile, names: readonly string[]): Promise<ImagePlan> {
    const all = snapshotOf(lp, names)
    let have = all.length
    while (have > 0 && !(await this.hasImage(all[have - 1].tag))) have--
    let stages: Stage[] = []
    if (have === 0 && !(await this.hasImage(imageTag(lp)))) {
      const chain = stagesOf(lp)
      let first = chain.length - 1
      while (first > 0 && !(await this.hasImage(chain[first - 1].tag))) first--
      stages = chain.slice(first)
    }
    const from = stages[0]?.from
    const pull = from === imageRef(lp.profile.base) && !(await this.hasImage(from)) ? lp.profile.base : null
    return { pull, stages, levels: all.slice(have), names: all.at(-1)?.names ?? [] }
  }

  private hasImage(ref: string) {
    return this.docker.json("GET", `/images/${encodeURIComponent(ref)}/json`).then(
      () => true,
      () => false,
    )
  }

  /** pull and build what the plan says, the profile's image first and then each level, and return the image the nodes run */
  private async prepareImage(lp: LoadedProfile, plan: ImagePlan) {
    if (plan.pull) {
      this.stage("pull", "building")
      await this.pullBase(plan.pull)
    }
    if (plan.stages.length) {
      this.stage(`build:${lp.profile.name}`, "building")
      await this.build(lp, plan.stages)
    }
    for (const level of plan.levels) {
      this.stage(`addon:${level.addon.addon.name}`, "building")
      await this.buildLevel(lp, level)
    }
    const image = snapshotTag(lp, plan.names)
    if (plan.stages.length || plan.levels.length) await this.sweepImages(image)
    return image
  }

  /** the profile's own image: these stages of it in order, the first on the base image or the stage below it */
  private async build(lp: LoadedProfile, stages: Stage[]) {
    const p = lp.profile
    this.log(`Preparing the ${p.title} sandbox image`)
    const staged = typeof p.prepare !== "string"
    for (const s of stages) {
      if (staged) this.log(`Preparing its ${s.name} stage`)
      const r = await this.buildImage(lp, { ...s, names: [], cache: BUILD_CACHE, stage: s.tag !== imageTag(lp) })
      if (r) throw new Error(`Preparing the ${p.title} image failed${staged ? ` in its ${s.name} stage` : ""} (exit ${r.code}):\n${r.tail}`)
    }
  }

  /**
   * One snapshot level: the add-on's install on the level below. A level that fails, for its
   * script or for the engine, fails the start, and the add-on is no longer wanted and keeps the
   * error, so that the next start runs without it.
   */
  private async buildLevel(lp: LoadedProfile, level: Level) {
    const la = level.addon
    const what = `Adding ${la.addon.title} to the ${lp.profile.title} image`
    this.log(what)
    let why: string
    try {
      const r = await this.buildImage(lp, {
        from: level.from,
        tag: level.tag,
        names: level.names,
        script: installScript(la),
        env: addonEnv(la),
        cache: ADDON_CACHE,
        files: la.files,
      })
      if (!r) return
      why = `${what} failed (exit ${r.code}):\n${r.tail}`
    } catch (e) {
      // the engine's own failure, such as a commit it refuses or a full disk
      why = `${what} failed: ${(e as Error).message}`
    }
    throw this.dropAddon(lp.profile.name, la, why)
  }

  /**
   * Build one of the profile's images: a container of the image below runs `script` with a cache
   * mounted and its output in the log, and is committed with the profile's entrypoint and volumes
   * and the add-ons it holds. Answers null once the image is committed, or the script's exit
   * status and last lines when it failed. The container goes either way, with its anonymous volumes.
   */
  private async buildImage(lp: LoadedProfile, b: BuildSpec): Promise<{ code: number; tail: string } | null> {
    const p = lp.profile
    const below = await this.docker.json<{ Config: { Env?: string[]; Volumes?: Record<string, object> } }>("GET", `/images/${encodeURIComponent(b.from)}/json`)
    await this.docker.json("POST", "/volumes/create", { body: { Name: b.cache.volume, Labels: { [LABEL]: "cache" } } })
    const tmp = await this.docker.json<{ Id: string }>("POST", "/containers/create", {
      body: {
        Image: b.from,
        Entrypoint: ["sh", "-ec"],
        Cmd: [b.script],
        Env: b.env,
        Labels: { [LABEL]: "builder" },
        HostConfig: { Mounts: [{ Type: "volume", Source: b.cache.volume, Target: b.cache.path }] },
      },
    })
    try {
      if (b.files.length) {
        await this.docker.buffer("PUT", `/containers/${tmp.Id}/archive?path=/`, { raw: tarFiles(b.files), contentType: "application/x-tar" })
      }
      await this.docker.buffer("POST", `/containers/${tmp.Id}/start`)
      const following = this.follow(tmp.Id).catch(() => {})
      // a first build downloads every tool it installs, which takes a long time on a slow link
      const wait = await this.docker.json<{ StatusCode: number }>("POST", `/containers/${tmp.Id}/wait`, { timeoutMs: 3_600_000 })
      await following
      if (wait.StatusCode !== 0) {
        const logs = demux(await this.docker.buffer("GET", `/containers/${tmp.Id}/logs?stdout=1&stderr=1&tail=20`))
        return { code: wait.StatusCode, tail: (logs.stdout + logs.stderr).trim().split("\n").slice(-5).join("\n") }
      }
      const [repo, version] = b.tag.split(":")
      await this.docker.buffer(
        "POST",
        `/commit?container=${tmp.Id}&repo=${encodeURIComponent(repo)}&tag=${version}&comment=${encodeURIComponent("switchyard sandbox")}`,
        {
          body: {
            Entrypoint: p.entrypoint,
            Cmd: [],
            Env: below.Config.Env ?? [],
            WorkingDir: "/root",
            // the profile's volumes are a node's: the next stage's build would lose what it wrote in them
            Volumes: { ...(below.Config.Volumes ?? {}), ...(b.stage ? {} : Object.fromEntries(p.volumes.map((v) => [v, {}]))) },
            Labels: b.stage
              ? { [LABEL]: "stage", [`${LABEL}.profile`]: p.name }
              : { [LABEL]: "image", [`${LABEL}.profile`]: p.name, [`${LABEL}.addons`]: b.names.join(",") },
          },
        },
      )
      this.log(`Built ${b.tag}`)
      return null
    } finally {
      await this.docker.buffer("DELETE", `/containers/${tmp.Id}?force=1&v=1`).catch(() => {})
    }
  }

  /**
   * Remove the sandbox images no start needs: all but each profile's own image and its stages, the
   * levels of the add-ons that are on, and the image of the running sandbox or of the one starting
   * (`also`). The engine refuses an image a container uses or another image is built on, so each
   * pass removes what it can and a chain goes from the top down; what it still refuses goes on a
   * later sweep.
   */
  private async sweepImages(also?: string) {
    const keep = new Set([...(also ? [also] : []), ...(this.active ? [this.active.image] : [])])
    for (const lp of this.profiles.values()) {
      for (const s of stagesOf(lp)) keep.add(s.tag)
      for (const l of snapshotOf(lp, this.wantedSet[lp.profile.name] ?? [])) keep.add(l.tag)
    }
    const list = (kind: string) => {
      const filters = encodeURIComponent(JSON.stringify({ label: [`${LABEL}=${kind}`] }))
      return this.docker.json<{ Id: string; RepoTags?: string[] }[]>("GET", `/images/json?filters=${filters}`).catch(() => [])
    }
    for (;;) {
      // the images before the stages they are built on
      const images = [...(await list("image")), ...(await list("stage"))]
      const stale = images.filter((i) => !i.RepoTags?.some((t) => keep.has(t)))
      let gone = 0
      for (const img of stale) {
        await this.docker.buffer("DELETE", `/images/${img.Id}`).then(
          () => gone++,
          () => {},
        )
      }
      if (!gone || gone === stale.length) return
    }
  }

  private async pullBase(ref: string) {
    const { fromImage, tag } = pullParams(ref)
    this.log(`Pulling ${refName(ref)} (first run only)`)
    let lastStatus = ""
    await this.docker.progress("POST", `/images/create?fromImage=${encodeURIComponent(fromImage)}&tag=${encodeURIComponent(tag)}`, {}, (o) => {
      const s = String(o.status ?? "")
      if (s && s !== lastStatus && !o.progressDetail) this.log(s)
      lastStatus = s
    })
  }

  private async ensureNetwork(profile: string) {
    const name = `switchyard-${profile}`
    const have = await this.docker.json("GET", `/networks/${name}`).catch(() => null)
    if (!have) {
      await this.docker.json("POST", "/networks/create", {
        body: { Name: name, Driver: "bridge", Labels: { [LABEL]: "1", [`${LABEL}.profile`]: profile } },
      })
    }
    return name
  }

  /**
   * a pull-through cache of Docker Hub on the sandbox network, as http://mirror:5000. Nodes
   * whose engines list it as a mirror pull through it, so an image costs one Docker Hub pull
   * however many nodes need it, and resets and recreates download nothing again. Engines
   * fall back to Docker Hub when a mirror fails, so a cache that cannot start only logs.
   */
  private async startMirror(profile: string, network: string): Promise<string | undefined> {
    try {
      const have = await this.docker.json("GET", `/images/${encodeURIComponent(imageRef(MIRROR.image))}/json`).catch(() => null)
      if (!have) await this.pullBase(MIRROR.image)
      await this.docker.json("POST", "/volumes/create", { body: { Name: MIRROR.volume, Labels: { [LABEL]: "mirror" } } })
      const env = ["REGISTRY_PROXY_REMOTEURL=https://registry-1.docker.io", "REGISTRY_LOG_LEVEL=warn", "OTEL_TRACES_EXPORTER=none"]
      // optional: a Docker Hub account raises the pull limit above the anonymous one
      const { SWITCHYARD_HUB_USERNAME: user, SWITCHYARD_HUB_TOKEN: token } = process.env
      if (user && token) env.push(`REGISTRY_PROXY_USERNAME=${user}`, `REGISTRY_PROXY_PASSWORD=${token}`)
      const created = await this.docker.json<{ Id: string }>("POST", `/containers/create?name=switchyard-${profile}-${MIRROR.alias}`, {
        body: {
          Image: imageRef(MIRROR.image),
          Env: env,
          Labels: { [LABEL]: "mirror", [`${LABEL}.profile`]: profile },
          HostConfig: { NetworkMode: network, Mounts: [{ Type: "volume", Source: MIRROR.volume, Target: "/var/lib/registry" }] },
          NetworkingConfig: { EndpointsConfig: { [network]: { Aliases: [MIRROR.alias] } } },
        },
      })
      await this.docker.buffer("POST", `/containers/${created.Id}/start`)
      this.log(`Docker Hub cache running${user && token ? ` as ${user}` : ""}`)
      return created.Id
    } catch (e) {
      this.log(`The Docker Hub cache did not start, so nodes pull from Docker Hub directly: ${(e as Error).message}`)
      return undefined
    }
  }

  private async createNode(n: number) {
    const a = this.running
    const p = a.lp.profile
    const first = n === 1
    const host = this.overrides.host ?? "127.0.0.1"
    if (first) {
      a.ports = []
      // a port busy on loopback is busy for the learner too, even where a bind to every network
      // would still be allowed next to it
      for (const x of this.overrides.ports ?? p.ports) {
        if ((await portFree(x)) && (isLoopback(host) || (await portFree(x, host)))) a.ports.push(x)
        else this.log(`Port ${x} is busy on this machine; it will not be published from the sandbox`)
      }
      if (p.editor) {
        a.editor = { port: await editorHostPort(p.editor.port), token: newEditorToken() }
        this.log(`The editor will be on 127.0.0.1:${a.editor.port}`)
      }
    }
    const ports = first ? a.ports : []
    // the editor stays on 127.0.0.1, where the runner reaches it for a browser on any machine
    const bindings: Record<string, { HostIp: string; HostPort: string }[]> = Object.fromEntries(
      ports.map((x) => [`${x}/tcp`, [{ HostIp: host, HostPort: String(x) }]]),
    )
    if (first && p.editor && a.editor) bindings[`${p.editor.port}/tcp`] = [{ HostIp: "127.0.0.1", HostPort: String(a.editor.port) }]
    const name = `switchyard-${p.name}-${n}`
    const body = {
      Image: a.image,
      Hostname: `node${n}`,
      Labels: { [LABEL]: "1", [`${LABEL}.profile`]: p.name, [`${LABEL}.node`]: String(n) },
      ExposedPorts: Object.fromEntries(Object.keys(bindings).map((k) => [k, {}])),
      HostConfig: {
        Privileged: p.privileged,
        Init: true,
        Memory: a.memory * 1024 * 1024,
        MemorySwap: a.memory * 1024 * 1024 * 2,
        NanoCpus: Math.round(a.cpus * 1e9),
        PidsLimit: 4096,
        NetworkMode: a.network,
        PortBindings: bindings,
        // the add-ons' downloads and stashes, shared by the nodes and kept between sandboxes
        ...(a.lp.addons.length ? { Mounts: [{ Type: "volume", Source: ADDON_CACHE.volume, Target: ADDON_CACHE.path }] } : {}),
      },
      NetworkingConfig: { EndpointsConfig: { [a.network]: { Aliases: [`node${n}`] } } },
    }
    const created = await this.docker.json<{ Id: string }>("POST", `/containers/create?name=${encodeURIComponent(name)}`, { body })
    this.nodes.set(n, { id: created.Id, name })
    // a new node has what its image has
    this.installed.set(n, new Set(a.addons))
    this.nodeInfo.set(n, { n, container: name, phase: "starting" })
    this.publish()
    if (first && a.editor) {
      // a file, not an environment variable, so the token never shows in the learner's `env` or in `docker inspect`
      const token = { name: "etc/switchyard/editor-token", content: new TextEncoder().encode(a.editor.token), mode: 0o600 }
      await this.docker.buffer("PUT", `/containers/${created.Id}/archive?path=/`, { raw: tarFiles([token]), contentType: "application/x-tar" })
    }
    await this.docker.buffer("POST", `/containers/${created.Id}/start`)
  }

  private async waitReady(n: number) {
    const a = this.running
    const p = a.lp.profile
    // runs inside the queued start, so it cannot wait on the queue like node() does
    const id = this.nodes.get(n)?.id
    if (!id) throw new SandboxError(`Node ${n} is not running`)
    const until = Date.now() + p.ready.timeout * 1000
    while (Date.now() < until) {
      const r = await this.execRaw(id, ["sh", "-c", p.ready.run], 10_000).catch(() => null)
      if (r && r.code === 0) {
        // the learner's folder is theirs
        const user = accountOf(p)
        await this.execRaw(id, ["mkdir", "-p", p.workdir], 5000, accountEnv(user), user)
        // the add-ons its image has: one that never gets ready fails the start, and is no longer wanted
        for (const la of a.lp.addons) {
          if (!this.installed.get(n)?.has(la.addon.name)) continue
          const version = await this.waitAddonReady(la, id).catch((e: Error) => {
            throw this.dropAddon(p.name, la, e.message)
          })
          this.versions.set(la.addon.name, version)
        }
        const engine = r.stdout.trim()
        const info = this.nodeInfo.get(n)
        if (info) this.nodeInfo.set(n, { ...info, phase: "ready", engine })
        this.publish()
        this.log(`Node ${n} ready (${p.title} ${engine})`)
        return
      }
      const state = await this.docker.json<{ State: { Running: boolean; ExitCode: number } }>("GET", `/containers/${id}/json`)
      if (!state.State.Running) {
        const logs = demux(await this.docker.buffer("GET", `/containers/${id}/logs?stdout=1&stderr=1&tail=15`))
        throw new Error(
          `Node ${n} stopped while starting (exit ${state.State.ExitCode}). ${(logs.stderr || logs.stdout).trim().split("\n").slice(-3).join(" ")}`,
        )
      }
      await sleep(500)
    }
    throw new Error(`${p.title} on node ${n} did not become ready within ${p.ready.timeout} s.`)
  }

  private async execRaw(container: string, cmd: string[], timeoutMs: number, env = ["HOME=/root"], account: Account = ROOT): Promise<ExecResult> {
    const secs = Math.max(1, Math.ceil(timeoutMs / 1000))
    const ex = await this.docker.json<{ Id: string }>("POST", `/containers/${container}/exec`, {
      body: {
        AttachStdout: true,
        AttachStderr: true,
        Tty: false,
        User: account.user,
        WorkingDir: account.home,
        Env: env,
        Cmd: ["timeout", "-s", "KILL", String(secs), ...cmd],
      },
    })
    const started = Date.now()
    const raw = await this.docker.buffer("POST", `/exec/${ex.Id}/start`, { body: { Detach: false, Tty: false }, timeoutMs: timeoutMs + 5000 })
    const info = await this.docker.json<{ ExitCode: number }>("GET", `/exec/${ex.Id}/json`)
    const { stdout, stderr } = demux(raw)
    const timedOut = info.ExitCode === 137 && Date.now() - started >= secs * 1000 - 50
    return { code: info.ExitCode, stdout, stderr, timedOut }
  }

  /** the container of a running node, after any start or reset in progress */
  /** the running sandbox, for steps that only happen once it has started */
  private get running() {
    if (!this.active) throw new SandboxError("No sandbox is running")
    return this.active
  }

  private async node(n = 1) {
    // add-ons go on while the learner works: only a start or a reset holds a node back
    if (!this.reconciling) await this.queue
    const node = this.nodes.get(n)
    if (!node) throw new SandboxError(`Node ${n} is not running`)
    return node.id
  }

  /** run a shell command on a node (checks, setup scripts) as the profile's user, in their home */
  async exec(cmd: string, opts: { node?: number; timeoutMs?: number } = {}) {
    const id = await this.node(opts.node)
    const user = accountOf(this.running.lp.profile)
    return this.execRaw(id, ["sh", "-c", cmd], Math.min(opts.timeoutMs ?? 30_000, MAX_EXEC_MS), accountEnv(user), user)
  }

  /**
   * write a file on a node, creating its folder, as root, so a setup can write anywhere; under the
   * profile's user's home, what it makes is the user's. Through the node's shell, not the archive
   * API, which does not see mounts made inside the node, such as one a lesson makes in the user's home
   */
  async write(file: string, content: string, opts: { mode?: number; node?: number } = {}) {
    if (!file.startsWith("/")) throw new Error("Path must be absolute")
    const id = await this.node(opts.node)
    const f = path.posix.normalize(file)
    const mode = (opts.mode ?? 0o644).toString(8)
    const owner = ownerOf(f, accountOf(this.running.lp.profile))
    const r = await this.execRaw(id, ["sh", "-c", WRITE_SCRIPT, "sh", f, content, mode, owner], 10_000)
    if (r.code !== 0) throw new Error(`Could not write ${file}: ${r.stderr.trim() || `exit ${r.code}`}`)
  }

  /**
   * soft: run the profile's reset on every node, which keeps pulled images.
   * hard: throw the nodes away and start the last requested sandbox again, with its add-ons and
   * no others: the one way back to a sandbox with nothing the lesson on screen does not use.
   */
  reset(mode: "soft" | "hard"): Promise<void> {
    return this.serial(async () => {
      const a = this.active
      if (mode === "soft" && a && this.info.phase === "ready") {
        this.publish({ phase: "resetting", message: "Resetting the sandbox" })
        try {
          await Promise.all(
            [...this.nodes].map(async ([n, { id }]) => {
              // the add-ons' resets first, in name order: Docker's needs its daemon, which the profile's spares
              for (const la of a.lp.addons) {
                if (!la.addon.reset || !this.installed.get(n)?.has(la.addon.name)) continue
                const r = await this.execRaw(id, ["sh", "-c", la.addon.reset], 120_000, addonEnv(la))
                if (r.code !== 0) this.log(`Node ${n}: the ${la.addon.title} reset finished with exit ${r.code}`)
              }
              const r = await this.execRaw(id, ["sh", "-c", a.lp.profile.reset], 120_000)
              if (r.code !== 0) this.log(`Node ${n}: reset finished with exit ${r.code}`)
            }),
          )
        } finally {
          this.publish({})
        }
        this.log(`Sandbox reset (${this.nodes.size} node${this.nodes.size === 1 ? "" : "s"})`)
        return
      }
      const req = this.lastReq
      this.publish({ phase: "resetting", message: "Recreating the sandbox" })
      await this.teardown()
      if (req) this.setWanted(req.profile, req.addons ?? [])
      // straight on to the start's own stages, so the app never sees a stopped sandbox on the way
      if (!req) {
        this.setup = []
        this.publish({})
        return
      }
      await this.ensureNow(req, true)
      this.log("Sandbox recreated from scratch")
    })
  }

  private async removeNode(n: number) {
    const node = this.nodes.get(n)
    this.nodes.delete(n)
    this.nodeInfo.delete(n)
    this.installed.delete(n)
    if (!node) return
    const stop = this.active?.lp.profile.stop
    if (stop) await this.execRaw(node.id, ["sh", "-c", stop], 10_000).catch(() => {})
    await this.docker.buffer("DELETE", `/containers/${node.id}?force=1&v=1`).catch((e: DockerError) => {
      if (!(e instanceof DockerError) || e.status !== 404) this.log(`Could not remove ${node.name}: ${e.message}`)
    })
  }

  private async teardown() {
    for (const s of this.shells) s.close()
    this.shells.clear()
    await Promise.all([...this.nodes.keys()].map((n) => this.removeNode(n)))
    const { network, mirror } = this.active ?? {}
    this.active = null
    this.versions.clear()
    // the container only: its volume keeps the cache for the next sandbox
    if (mirror) await this.docker.buffer("DELETE", `/containers/${mirror}?force=1`).catch(() => {})
    if (network) {
      await this.docker.buffer("DELETE", `/networks/${network}`).catch((e: DockerError) => {
        if (!(e instanceof DockerError) || e.status !== 404) this.log(`Could not remove the network ${network}: ${e.message}`)
      })
    }
  }

  /** remove every node and the network */
  destroy(): Promise<void> {
    return this.serial(async () => {
      await this.teardown()
      this.setup = []
      this.publish({})
    })
  }

  /** interactive shell with a TTY on a node, as the profile's user: the profile's shell, or the one named */
  async openShell(n: number, cols: number, rows: number, named?: string): Promise<Shell> {
    const container = await this.node(n)
    const p = this.running.lp.profile
    // every process started from this shell inherits the session id, so closing the
    // shell can also stop whatever is still running in it (docker logs -f, a foreground run…)
    const session = crypto.randomBytes(6).toString("hex")
    const ex = await this.docker.json<{ Id: string }>("POST", `/containers/${container}/exec`, { body: shellExec(p, accountOf(p), session, named) })
    const sock: RawStream = await this.docker.hijack(`/exec/${ex.Id}/start`, { Detach: false, Tty: true, ConsoleSize: [rows, cols] })
    const exitCbs: ((code: number) => void)[] = []
    let closed = false
    const finish = async () => {
      if (closed) return
      closed = true
      this.shells.delete(shell)
      const info = await this.docker.json<{ ExitCode: number | null }>("GET", `/exec/${ex.Id}/json`).catch(() => null)
      for (const cb of exitCbs) cb(info?.ExitCode ?? 0)
    }
    const shell: Shell = {
      write: (d) => {
        if (!closed) sock.write(d)
      },
      resize: (c, r) => {
        if (closed) return
        this.docker.buffer("POST", `/exec/${ex.Id}/resize?h=${Math.max(1, r)}&w=${Math.max(1, c)}`).catch(() => {})
      },
      close: () => {
        if (closed) return
        sock.end()
        const kill = `for p in /proc/[0-9]*; do grep -q 'SWITCHYARD_SESSION=${session}' "$p/environ" 2>/dev/null && kill -HUP "\${p#/proc/}" 2>/dev/null; done; true`
        this.execRaw(container, ["sh", "-c", kill], 10_000).catch(() => {})
      },
      onData: (cb) => {
        // one decoder per listener: a UTF-8 character can arrive split across chunks
        const dec = new TextDecoder()
        sock.onData((b) => cb(dec.decode(b, { stream: true })))
      },
      onExit: (cb) => void exitCbs.push(cb),
    }
    sock.onClose(finish)
    this.shells.add(shell)
    return shell
  }
}
