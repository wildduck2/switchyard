/**
 * Sandbox profiles: `sandboxes/<name>/profile.yaml` says how to prepare the image a
 * sandbox node runs, how to start a shell in it, how to tell it is ready and how to
 * reset it. The runner only starts profiles it finds in the repo, so the browser can
 * never name an image, a command or a mount.
 *
 * A profile starts from an image (`base`) or from another profile (`extends`). One that extends
 * another is built on that profile's image and takes every setting it leaves out from it.
 */
import { ContentError } from "./compiler/errors"
import { list, type Obj, str, yamlAt } from "./compiler/yaml"

export interface Profile {
  name: string
  title: string
  description: string
  /** the image the profile starts from, pinned by digest; a profile that extends another has `extends` instead */
  base?: string
  /** the profile this one is built on: its image, and every setting this one leaves out */
  extends?: string
  prepare: string
  /** folder next to profile.yaml whose tree is copied into the image before `prepare` runs */
  files?: string
  entrypoint: string[]
  privileged: boolean
  shell: string[]
  /** the learner's working folder, created when a node is ready; shells start in $HOME */
  workdir: string
  /** per node: memory in MiB and CPUs */
  resources: { memory: number; cpus: number }
  nodes: { default: number; max: number }
  /** forwarded from node 1 to the same port on the learner's 127.0.0.1 */
  ports: number[]
  /** paths each node keeps on a volume of its own, such as dockerd's data root, which overlayfs cannot hold */
  volumes: string[]
  /** VS Code in node 1: the port its gate listens on, published on the learner's 127.0.0.1 */
  editor?: { port: number }
  ready: { run: string; timeout: number }
  /** soft reset, run on every node */
  reset: string
  /**
   * run on every node just before it is removed, for what would keep it from dying, such as
   * NFS clients whose server would die with them. Its errors are ignored, and it gets 10 s.
   */
  stop?: string
  /**
   * run a pull-through cache of Docker Hub beside the nodes, reachable as http://mirror:5000.
   * The profile points its engines at it; three nodes pulling one image then cost one pull.
   */
  mirror: boolean
}

export const MAX_NODES = 9

/** "8080-8089,9090" or ["8080-8089", 9090] → sorted unique valid ports */
export function parsePorts(spec: string | (string | number)[]): number[] {
  const parts = typeof spec === "string" ? spec.split(",") : spec.map(String)
  const out = new Set<number>()
  for (const part of parts.map((x) => x.trim()).filter(Boolean)) {
    const [a, b] = part.split("-").map(Number)
    for (let p = a; p <= (b || a); p++) if (p > 0 && p < 65536) out.add(p)
  }
  return [...out].sort((x, y) => x - y)
}

const strings = (o: Obj, k: string, file: string): string[] => {
  const v = o[k]
  if (!Array.isArray(v) || !v.length || v.some((x) => typeof x !== "string")) throw new ContentError(file, null, `"${k}" must be a list of strings`)
  return v as string[]
}

const num = (o: Obj, k: string, file: string, fallback: number, ok: (n: number) => boolean, what: string): number => {
  const v = o[k] ?? fallback
  if (typeof v !== "number" || !ok(v)) throw new ContentError(file, null, `"${k}" must be ${what}`)
  return v
}

const whole = (min: number, max: number) => (n: number) => Number.isInteger(n) && n >= min && n <= max

/** which profile a profile.yaml extends, read before the file is parsed, so that its parent can be parsed first */
export function profileExtends(src: string, file: string): string | undefined {
  return str(yamlAt(src, file, 1), "extends", file, null, false) || undefined
}

/** `ports`: a list like [8080-8089, 9090], or none */
function portsOf(o: Obj, file: string): number[] {
  const spec = o.ports ?? []
  if (typeof spec !== "string" && !Array.isArray(spec)) throw new ContentError(file, null, `"ports" must be a list like [8080-8089, 9090]`)
  return parsePorts(spec as string | (string | number)[])
}

/** `editor`: { port } and nothing else, the port a whole number from 1 to 65535 */
function editorOf(o: Obj, file: string): { port: number } {
  const e = o.editor
  const keys = e && typeof e === "object" && !Array.isArray(e) ? Object.keys(e) : []
  const port = keys.length === 1 && keys[0] === "port" ? (e as Obj).port : undefined
  if (typeof port !== "number" || !Number.isInteger(port) || port < 1 || port > 65535) throw new ContentError(file, null, `"editor" must be { port: <number> }`)
  return { port }
}

/** `volumes`: absolute paths, each kept once */
function volumesOf(o: Obj, file: string): string[] {
  const v = o.volumes ?? []
  if (!Array.isArray(v) || !v.every((x) => typeof x === "string" && /^\/[^\0]*[^/\0]$/.test(x)))
    throw new ContentError(file, null, `"volumes" must be a list of absolute paths, like [/var/lib/docker]`)
  return [...new Set(v as string[])]
}

/**
 * Parse a profile.yaml. One with `extends` needs the profile it names as `parent`, parsed
 * already: every setting it leaves out is the parent's.
 */
export function parseProfile(src: string, file: string, parent?: Profile): Profile {
  const o = yamlAt(src, file, 1)
  const name = str(o, "name", file, null)
  if (!/^[a-z][a-z0-9-]*$/.test(name)) throw new ContentError(file, null, `name "${name}" must be lowercase letters, digits and dashes`)
  if (list(o, "services").length) throw new ContentError(file, null, "services are not supported yet")
  const ext = str(o, "extends", file, null, false) || undefined
  if (ext && o.base !== undefined) throw new ContentError(file, null, `a profile has "base" or "extends", not both`)
  if (ext && parent?.name !== ext) throw new ContentError(file, null, `"extends: ${ext}" needs the ${ext} profile`)
  const from = ext ? parent : undefined
  // a setting the profile leaves out is its parent's, when it has one
  const or = <K extends keyof Profile>(k: K, parse: () => Profile[K]): Profile[K] => (o[k] === undefined && from ? from[k] : parse())
  const res = (o.resources ?? {}) as Obj
  const nodes = (o.nodes ?? {}) as Obj
  const ready = (o.ready ?? {}) as Obj
  const n = {
    default: num(nodes, "default", file, from?.nodes.default ?? 1, whole(1, MAX_NODES), `a whole number from 1 to ${MAX_NODES}`),
    max: num(nodes, "max", file, from?.nodes.max ?? 1, whole(1, MAX_NODES), `a whole number from 1 to ${MAX_NODES}`),
  }
  if (n.default > n.max) throw new ContentError(file, null, `nodes.default (${n.default}) is above nodes.max (${n.max})`)
  const ports = or("ports", () => portsOf(o, file))
  const editor = o.editor === undefined ? from?.editor : editorOf(o, file)
  if (editor && ports.includes(editor.port)) throw new ContentError(file, null, `"editor.port" ${editor.port} is also in "ports"`)
  return {
    name,
    title: str(o, "title", file, null),
    description: str(o, "description", file, null),
    ...(ext ? { extends: ext } : { base: str(o, "base", file, null) }),
    prepare: str(o, "prepare", file, null, false),
    files: str(o, "files", file, null, false) || undefined,
    entrypoint: or("entrypoint", () => strings(o, "entrypoint", file)),
    privileged: or("privileged", () => o.privileged === true),
    shell: or("shell", () => strings(o, "shell", file)),
    workdir: str(o, "workdir", file, null, false) || from?.workdir || "/root",
    resources: {
      memory: num(res, "memory", file, from?.resources.memory ?? 2048, whole(128, 65536), "a whole number of MiB from 128 to 65536"),
      cpus: num(res, "cpus", file, from?.resources.cpus ?? 2, (x) => x > 0 && x <= 64, "a number of CPUs from 0 to 64"),
    },
    nodes: n,
    ports,
    volumes: or("volumes", () => volumesOf(o, file)),
    ...(editor ? { editor } : {}),
    ready: {
      run: str(ready, "run", file, null, !from) || (from?.ready.run ?? ""),
      timeout: num(ready, "timeout", file, from?.ready.timeout ?? 60, whole(1, 600), "a whole number of seconds from 1 to 600"),
    },
    reset: str(o, "reset", file, null, !from) || (from?.reset ?? ""),
    stop: str(o, "stop", file, null, false) || from?.stop || undefined,
    mirror: or("mirror", () => o.mirror === true),
  }
}
