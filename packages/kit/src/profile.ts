/**
 * Sandbox profiles: `sandboxes/<name>/profile.yaml` says how to prepare the image a
 * sandbox node runs, how to start a shell in it, how to tell it is ready and how to
 * reset it. The runner only starts profiles it finds in the repo, so the browser can
 * never name an image, a command or a mount.
 *
 * What a course adds to a profile's machine is an add-on beside it (addon.ts).
 */
import { ContentError } from "./compiler/errors"
import { list, type Obj, str, yamlAt } from "./compiler/yaml"

/**
 * One step of a profile's build, committed as an image of its own on the step before it, so a
 * change to a step builds that step and the ones after it, and reuses the ones before it.
 */
export interface PrepareStage {
  /** lowercase letters, digits and dashes; it names the step's image */
  name: string
  /** the script the step runs, with sh -e */
  run: string
  /**
   * the paths of the profile's files the step copies in before it runs, a folder with its "/"; the
   * last step copies in every file no step before it did
   */
  files: string[]
}

export interface Profile {
  name: string
  title: string
  description: string
  /** the image the profile starts from, pinned by digest */
  base: string
  /** the script that builds the image on `base`, or the stages that do, in order */
  prepare: string | PrepareStage[]
  /** folder next to profile.yaml whose tree is copied into the image before `prepare` runs */
  files?: string
  entrypoint: string[]
  privileged: boolean
  shell: string[]
  /** the account the learner works as, its home /home/<user>; root when absent */
  user?: string
  /** the learner's working folder, created as the profile's user when a node is ready; shells start in $HOME */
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

const KEYS = new Set([
  "name",
  "title",
  "description",
  "base",
  "prepare",
  "files",
  "entrypoint",
  "privileged",
  "shell",
  "user",
  "workdir",
  "resources",
  "nodes",
  "ports",
  "volumes",
  "editor",
  "ready",
  "reset",
  "stop",
  "mirror",
  "services",
])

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

/** `prepare`: a script, or a list of stages { name, run, files }, each name its own */
function prepareOf(o: Obj, file: string): string | PrepareStage[] {
  if (!Array.isArray(o.prepare)) return str(o, "prepare", file, null, false)
  const bad = (why: string) => new ContentError(file, null, `"prepare" ${why}`)
  if (!o.prepare.length) throw bad("must list at least one stage")
  const seen = new Set<string>()
  return o.prepare.map((s: unknown, i): PrepareStage => {
    if (!s || typeof s !== "object" || Array.isArray(s)) throw bad(`stage ${i + 1} must be { name, run, files }`)
    const stage = s as Obj
    const name = stage.name
    if (typeof name !== "string" || !/^[a-z][a-z0-9-]*$/.test(name)) throw bad(`stage ${i + 1} must have a name of lowercase letters, digits and dashes`)
    if (seen.has(name)) throw bad(`names the stage "${name}" twice`)
    seen.add(name)
    for (const k of Object.keys(stage)) if (!["name", "run", "files"].includes(k)) throw bad(`stage "${name}" has an unknown key "${k}"`)
    if (typeof stage.run !== "string" || !stage.run.trim()) throw bad(`stage "${name}" must have a script to run`)
    const files = stage.files ?? []
    // a path in the profile's own tree: relative, and never out of it
    const inTree = (f: unknown) => typeof f === "string" && /^[^/]/.test(f) && !f.split("/").includes("..")
    if (!Array.isArray(files) || !files.every(inTree))
      throw bad(`stage "${name}" must list its files as paths in the profile's files, like [usr/local/lib/sandbox/get]`)
    return { name, run: str(stage, "run", file, null), files: files as string[] }
  })
}

/** `volumes`: absolute paths, each kept once */
function volumesOf(o: Obj, file: string): string[] {
  const v = o.volumes ?? []
  if (!Array.isArray(v) || !v.every((x) => typeof x === "string" && /^\/[^\0]*[^/\0]$/.test(x)))
    throw new ContentError(file, null, `"volumes" must be a list of absolute paths, like [/var/lib/docker]`)
  return [...new Set(v as string[])]
}

/** `user`: an account name other than root, or none */
function userOf(o: Obj, file: string): string | undefined {
  const u = o.user
  if (u === undefined) return undefined
  if (typeof u !== "string" || u === "root" || !/^[a-z][a-z0-9_-]{0,31}$/.test(u))
    throw new ContentError(file, null, `"user" must be an account name other than root, like learner`)
  return u
}

/** Parse a profile.yaml */
export function parseProfile(src: string, file: string): Profile {
  const o = yamlAt(src, file, 1)
  for (const k of Object.keys(o)) if (!KEYS.has(k)) throw new ContentError(file, null, `unknown key "${k}"`)
  const name = str(o, "name", file, null)
  if (!/^[a-z][a-z0-9-]*$/.test(name)) throw new ContentError(file, null, `name "${name}" must be lowercase letters, digits and dashes`)
  if (list(o, "services").length) throw new ContentError(file, null, "services are not supported yet")
  const res = (o.resources ?? {}) as Obj
  const nodes = (o.nodes ?? {}) as Obj
  const ready = (o.ready ?? {}) as Obj
  const n = {
    default: num(nodes, "default", file, 1, whole(1, MAX_NODES), `a whole number from 1 to ${MAX_NODES}`),
    max: num(nodes, "max", file, 1, whole(1, MAX_NODES), `a whole number from 1 to ${MAX_NODES}`),
  }
  if (n.default > n.max) throw new ContentError(file, null, `nodes.default (${n.default}) is above nodes.max (${n.max})`)
  const ports = portsOf(o, file)
  const editor = o.editor === undefined ? undefined : editorOf(o, file)
  if (editor && ports.includes(editor.port)) throw new ContentError(file, null, `"editor.port" ${editor.port} is also in "ports"`)
  const user = userOf(o, file)
  return {
    name,
    title: str(o, "title", file, null),
    description: str(o, "description", file, null),
    base: str(o, "base", file, null),
    prepare: prepareOf(o, file),
    files: str(o, "files", file, null, false) || undefined,
    entrypoint: strings(o, "entrypoint", file),
    privileged: o.privileged === true,
    shell: strings(o, "shell", file),
    ...(user ? { user } : {}),
    workdir: str(o, "workdir", file, null, false) || (user ? `/home/${user}` : "/root"),
    resources: {
      memory: num(res, "memory", file, 2048, whole(128, 65536), "a whole number of MiB from 128 to 65536"),
      cpus: num(res, "cpus", file, 2, (x) => x > 0 && x <= 64, "a number of CPUs from 0 to 64"),
    },
    nodes: n,
    ports,
    volumes: volumesOf(o, file),
    ...(editor ? { editor } : {}),
    ready: {
      run: str(ready, "run", file, null),
      timeout: num(ready, "timeout", file, 60, whole(1, 600), "a whole number of seconds from 1 to 600"),
    },
    reset: str(o, "reset", file, null),
    stop: str(o, "stop", file, null, false) || undefined,
    mirror: o.mirror === true,
  }
}
