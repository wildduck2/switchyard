/**
 * A Docker Engine in memory, for the runner's image tests: the routes a sandbox uses to pull,
 * build, commit, sweep and start, with the engine's refusals. An image a container uses, or one
 * another image was committed on, is refused removal with 409, as the classic store does.
 * `events` records what the engine was asked to do, in order.
 */
import { Docker, DockerError, type RequestOpts } from "../docker"

interface Image {
  Id: string
  refs: string[]
  Parent?: string
  Config: { Env: string[]; Volumes: Record<string, object>; Labels: Record<string, string>; Entrypoint?: string[] }
}

interface Container {
  Id: string
  name: string
  Image: string
  Labels: Record<string, string>
  body: Record<string, unknown>
  archives: Uint8Array[]
  Running: boolean
}

/** one exec: its command, its environment, whom and where it runs as and, once it ran, its exit status */
export interface FakeExec {
  Id: string
  container: string
  Cmd: string[]
  Env: string[]
  User: string
  WorkingDir: string
  code?: number
}

/** one frame of Docker's multiplexed stream: the stream, three zero bytes, the size, the payload */
export function frame(text: string, stream = 1) {
  const payload = new TextEncoder().encode(text)
  const out = new Uint8Array(8 + payload.length)
  out[0] = stream
  new DataView(out.buffer).setUint32(4, payload.length)
  out.set(payload, 8)
  return out
}

/** the files in a ustar archive, as tarFiles writes them */
export function readTar(buf: Uint8Array) {
  const out: { name: string; mode: number; content: string }[] = []
  const text = (from: number, len: number) => new TextDecoder().decode(buf.subarray(from, from + len)).replace(/\0.*$/s, "")
  for (let at = 0; at + 512 <= buf.length && buf[at] !== 0; ) {
    const size = Number.parseInt(text(at + 124, 12).trim(), 8)
    out.push({ name: text(at, 100), mode: Number.parseInt(text(at + 100, 8).trim(), 8), content: text(at + 512, size) })
    at += 512 + Math.ceil(size / 512) * 512
  }
  return out
}

let next = 0
const newId = () => (++next).toString(16).padStart(64, "0")

export class FakeDocker extends Docker {
  events: string[] = []
  images = new Map<string, Image>()
  containers = new Map<string, Container>()
  networks = new Set<string>()
  /** the exit status of a build whose container runs this image */
  exitFor: (image: string) => number = () => 0
  /** what a node's ready check prints */
  execOut = "1.0"
  /** every exec, in order */
  execs: FakeExec[] = []
  /** what an exec prints and exits with; by default `execOut` and 0 */
  onExec: (e: FakeExec) => { out?: string; code?: number } | Promise<{ out?: string; code?: number }> = () => ({})
  /** every container ever created, removed ones too, in order */
  history: Container[] = []
  /** why the engine refuses to commit this image, or null to commit it */
  failCommit: (ref: string) => string | null = () => null

  addImage(ref: string, labels: Record<string, string> = {}, volumes: Record<string, object> = {}, parent?: string) {
    const img: Image = { Id: `sha256:${newId()}`, refs: [ref], Parent: parent, Config: { Env: ["PATH=/usr/bin:/bin"], Volumes: volumes, Labels: labels } }
    this.images.set(img.Id, img)
    return img
  }

  find(ref: string) {
    return [...this.images.values()].find((i) => i.Id === ref || i.refs.includes(ref))
  }

  byName(name: string) {
    return [...this.containers.values()].find((c) => c.name === name)
  }

  override async request(method: string, p: string, opts: RequestOpts = {}): Promise<Response> {
    const url = new URL(`http://docker${p}`)
    const parts = url.pathname.split("/").slice(1).map(decodeURIComponent)
    const q = url.searchParams
    const body = (opts.body ?? {}) as Record<string, unknown>
    const json = (v: unknown, status = 200) => new Response(JSON.stringify(v), { status })
    const done = (status = 204) => new Response(null, { status })

    if (method === "GET" && url.pathname === "/images/json") {
      const want = ((JSON.parse(q.get("filters") ?? "{}") as { label?: string[] }).label ?? []).map((l) => l.split("="))
      const match = (i: Image) => want.every(([k, v]) => (v === undefined ? k in i.Config.Labels : i.Config.Labels[k] === v))
      return json([...this.images.values()].filter(match).map((i) => ({ Id: i.Id, RepoTags: i.refs.filter((r) => !r.includes("@")) })))
    }
    if (method === "GET" && parts[0] === "images" && parts[2] === "json") {
      const img = this.find(parts[1])
      if (!img) throw new DockerError(404, `No such image: ${parts[1]}`)
      return json({ Id: img.Id, Config: img.Config })
    }
    if (method === "POST" && url.pathname === "/images/create") {
      const tag = q.get("tag") ?? "latest"
      const ref = `${q.get("fromImage")}${tag.startsWith("sha256:") ? "@" : ":"}${tag}`
      this.events.push(`pull ${ref}`)
      this.addImage(ref)
      return new Response(`${JSON.stringify({ status: `Pulled ${ref}` })}\n`)
    }
    if (method === "DELETE" && parts[0] === "images") {
      const img = this.find(parts[1])
      if (!img) throw new DockerError(404, `No such image: ${parts[1]}`)
      if ([...this.images.values()].some((i) => i.Parent === img.Id)) throw new DockerError(409, "image has dependent child images")
      if ([...this.containers.values()].some((c) => this.find(c.Image)?.Id === img.Id)) throw new DockerError(409, "image is being used by a container")
      this.images.delete(img.Id)
      this.events.push(`rmi ${img.refs[0]}`)
      return json([{ Deleted: img.Id }])
    }
    if (method === "POST" && url.pathname === "/volumes/create") return json({}, 201)
    if (method === "GET" && url.pathname === "/containers/json") return json([])
    if (method === "POST" && url.pathname === "/containers/create") {
      const c: Container = {
        Id: newId(),
        name: q.get("name") ?? "",
        Image: String(body.Image),
        Labels: (body.Labels ?? {}) as Record<string, string>,
        body,
        archives: [],
        Running: false,
      }
      this.containers.set(c.Id, c)
      this.history.push(c)
      this.events.push(c.Labels["dev.switchyard"] === "builder" ? `build ${c.Image}` : `create ${c.name}`)
      return json({ Id: c.Id }, 201)
    }
    if (parts[0] === "containers") {
      const c = this.containers.get(parts[1])
      if (!c) throw new DockerError(404, `No such container: ${parts[1]}`)
      const what = parts[2]
      if (method === "PUT" && what === "archive") {
        c.archives.push(new Uint8Array(opts.raw as Uint8Array))
        return done(200)
      }
      if (method === "POST" && what === "start") {
        c.Running = true
        return done()
      }
      if (method === "GET" && what === "logs") return new Response(frame(q.get("follow") ? "step\n" : "E: failed\n"))
      if (method === "POST" && what === "wait") return json({ StatusCode: this.exitFor(c.Image) })
      if (method === "GET" && what === "json") return json({ State: { Running: c.Running, ExitCode: 0 } })
      if (method === "POST" && what === "exec") {
        const e: FakeExec = {
          Id: newId(),
          container: c.Id,
          Cmd: body.Cmd as string[],
          Env: (body.Env ?? []) as string[],
          User: (body.User ?? "") as string,
          WorkingDir: (body.WorkingDir ?? "") as string,
        }
        this.execs.push(e)
        return json({ Id: e.Id }, 201)
      }
      if (method === "POST" && what === "update") {
        Object.assign(c.body.HostConfig as object, body)
        this.events.push(`update ${c.name} ${body.Memory}`)
        return json({ Warnings: [] })
      }
      if (method === "DELETE" && !what) {
        this.containers.delete(c.Id)
        return done()
      }
    }
    if (method === "POST" && url.pathname === "/commit") {
      const c = this.containers.get(q.get("container") ?? "")
      if (!c) throw new DockerError(404, "No such container")
      const ref = `${q.get("repo")}:${q.get("tag")}`
      const why = this.failCommit(ref)
      if (why) throw new DockerError(500, why)
      const img = this.addImage(ref, body.Labels as Record<string, string>, body.Volumes as Record<string, object>, this.find(c.Image)?.Id)
      img.Config.Env = body.Env as string[]
      img.Config.Entrypoint = body.Entrypoint as string[]
      this.events.push(`commit ${ref}`)
      return json({ Id: img.Id }, 201)
    }
    if (method === "POST" && parts[0] === "exec" && parts[2] === "start") {
      const e = this.execs.find((x) => x.Id === parts[1])
      if (!e) throw new DockerError(404, `No such exec: ${parts[1]}`)
      const r = await this.onExec(e)
      e.code = r.code ?? 0
      return new Response(frame(r.out ?? `${this.execOut}\n`))
    }
    if (method === "GET" && parts[0] === "exec" && parts[2] === "json") return json({ ExitCode: this.execs.find((x) => x.Id === parts[1])?.code ?? 0 })
    if (method === "GET" && url.pathname === "/networks") return json([])
    if (method === "GET" && parts[0] === "networks") {
      if (!this.networks.has(parts[1])) throw new DockerError(404, `network ${parts[1]} not found`)
      return json({ Name: parts[1] })
    }
    if (method === "POST" && url.pathname === "/networks/create") {
      this.networks.add(String(body.Name))
      return json({ Id: String(body.Name) }, 201)
    }
    if (method === "DELETE" && parts[0] === "networks") {
      this.networks.delete(parts[1])
      return done()
    }
    throw new Error(`FakeDocker: no route for ${method} ${p}`)
  }
}
