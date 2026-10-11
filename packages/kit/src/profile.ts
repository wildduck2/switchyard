/**
 * Sandbox profiles: `sandboxes/<name>/profile.yaml` says how to prepare the image a
 * sandbox node runs, how to start a shell in it, how to tell it is ready and how to
 * reset it. The runner only starts profiles it finds in the repo, so the browser can
 * never name an image, a command or a mount.
 */
import { ContentError } from "./compiler/errors"
import { list, type Obj, str, yamlAt } from "./compiler/yaml"

export interface Profile {
  name: string
  title: string
  description: string
  base: string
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
  /** VS Code in node 1: openvscode-server listens on this port in the node, and the runner publishes it on 127.0.0.1 */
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

export function parseProfile(src: string, file: string): Profile {
  const o = yamlAt(src, file, 1)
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
  const ports = o.ports ?? []
  if (typeof ports !== "string" && !Array.isArray(ports)) throw new ContentError(file, null, `"ports" must be a list like [8080-8089, 9090]`)
  const portList = parsePorts(ports as string | (string | number)[])
  let editor: { port: number } | undefined
  if (o.editor !== undefined) {
    const e = o.editor
    const p = e && typeof e === "object" && !Array.isArray(e) ? (e as Obj).port : undefined
    if (typeof p !== "number" || !whole(1, 65535)(p)) throw new ContentError(file, null, `"editor" must be { port: N }, N a whole number from 1 to 65535`)
    if (portList.includes(p)) throw new ContentError(file, null, `"editor.port" ${p} is also in "ports"`)
    editor = { port: p }
  }
  return {
    name,
    title: str(o, "title", file, null),
    description: str(o, "description", file, null),
    base: str(o, "base", file, null),
    prepare: str(o, "prepare", file, null, false),
    files: str(o, "files", file, null, false) || undefined,
    entrypoint: strings(o, "entrypoint", file),
    privileged: o.privileged === true,
    shell: strings(o, "shell", file),
    workdir: str(o, "workdir", file, null, false) || "/root",
    resources: {
      memory: num(res, "memory", file, 2048, whole(128, 65536), "a whole number of MiB from 128 to 65536"),
      cpus: num(res, "cpus", file, 2, (x) => x > 0 && x <= 64, "a number of CPUs from 0 to 64"),
    },
    nodes: n,
    ports: portList,
    ...(editor ? { editor } : {}),
    ready: { run: str(ready, "run", file, null), timeout: num(ready, "timeout", file, 60, whole(1, 600), "a whole number of seconds from 1 to 600") },
    reset: str(o, "reset", file, null),
    stop: str(o, "stop", file, null, false) || undefined,
    mirror: o.mirror === true,
  }
}
