import { describe, expect, it } from "bun:test"

import { readProfiles } from "../../cli/fs"
import { ContentError } from "../compiler"
import { parsePorts, parseProfile, profileExtends } from "../profile"

const base = `
name: docker
title: Docker Engine
description: One engine per node.
base: docker:dind
prepare: apk add bash
entrypoint: [/usr/local/bin/sandbox-dockerd, supervise]
privileged: true
shell: [bash, -l]
workdir: /root/lab
ready: { run: docker info, timeout: 60 }
reset: docker ps -aq | xargs -r docker rm -f
`

describe("parseProfile", () => {
  it("fills defaults", () => {
    const p = parseProfile(base, "p.yaml")
    expect(p).toMatchObject({ name: "docker", resources: { memory: 2048, cpus: 2 }, nodes: { default: 1, max: 1 }, ports: [], files: undefined, mirror: false })
    expect(p.stop).toBeUndefined()
  })
  it("keeps the stop script", () => {
    expect(parseProfile(`${base}stop: umount -a -t nfs4`, "p.yaml").stop).toBe("umount -a -t nfs4")
  })
  it("parses ports, nodes and resources", () => {
    const p = parseProfile(`${base}ports: [8080-8082, 9090]\nnodes: { default: 1, max: 3 }\nresources: { memory: 1024, cpus: 1.5 }\nfiles: files/`, "p.yaml")
    expect(p.ports).toEqual([8080, 8081, 8082, 9090])
    expect(p.nodes).toEqual({ default: 1, max: 3 })
    expect(p.resources).toEqual({ memory: 1024, cpus: 1.5 })
    expect(p.files).toBe("files/")
  })
  it("turns the Docker Hub mirror on only for true", () => {
    expect(parseProfile(`${base}mirror: true`, "p.yaml").mirror).toBe(true)
    expect(parseProfile(`${base}mirror: yes please`, "p.yaml").mirror).toBe(false)
  })
  it("rejects a bad name, missing fields, default above max, and services", () => {
    expect(() => parseProfile(base.replace("name: docker", "name: Docker!"), "p.yaml")).toThrow(ContentError)
    expect(() => parseProfile(base.replace("base: docker:dind\n", ""), "p.yaml")).toThrow(/missing "base"/)
    expect(() => parseProfile(`${base}nodes: { default: 4, max: 3 }`, "p.yaml")).toThrow(/default/)
    expect(() => parseProfile(`${base}services: [{ name: git }]`, "p.yaml")).toThrow(/services/)
  })
})

describe("parsePorts", () => {
  it("expands ranges, drops junk and duplicates", () => {
    expect(parsePorts("8080-8082,9090, 9090,0,70000")).toEqual([8080, 8081, 8082, 9090])
    expect(parsePorts(["8080-8081", 9090])).toEqual([8080, 8081, 9090])
  })
})

describe("shipped profiles", () => {
  it("the docker profile parses", () => {
    const p = readProfiles(`${import.meta.dir}/../../../..`).get("docker")
    expect(p?.nodes.max).toBe(3)
    expect(p?.entrypoint).toEqual(["/usr/local/bin/sandbox-dockerd", "supervise"])
    expect(p?.mirror).toBe(true)
  })
})

describe("editor", () => {
  it("reads the port VS Code's gate listens on in node 1", () => {
    expect(parseProfile(`${base}editor: { port: 8090 }`, "p.yaml").editor).toEqual({ port: 8090 })
  })
  it("has no editor unless it says so", () => {
    expect(parseProfile(base, "p.yaml").editor).toBeUndefined()
  })
  for (const bad of ["[nvim]", "8090", "{ port: 0 }", "{ port: 70000 }", "{ port: 8090.5 }", '{ port: "8090" }', "{ port: 8090, host: x }"])
    it(`refuses editor: ${bad}`, () => {
      expect(() => parseProfile(`${base}editor: ${bad}`, "p.yaml")).toThrow('"editor" must be { port: <number> }')
    })
  it("refuses a port the profile also publishes as one of its ports", () => {
    expect(() => parseProfile(`${base}ports: [8080-8090]\neditor: { port: 8090 }`, "p.yaml")).toThrow('"editor.port" 8090 is also in "ports"')
  })
})

const LINUX = `name: linux
title: Linux
description: The machine.
base: ubuntu:26.04@sha256:${"a".repeat(64)}
prepare: echo base
files: files/
entrypoint: [/usr/local/bin/sandbox-dockerd, supervise]
privileged: true
shell: [bash, -l]
workdir: /root/lab
resources: { memory: 2048, cpus: 2 }
nodes: { default: 1, max: 3 }
ports: [8080-8081]
volumes: [/var/lib/docker]
mirror: true
editor: { port: 8090 }
ready: { run: sandbox-ready, timeout: 90 }
reset: sandbox-reset
stop: sandbox-stop
`
const LAYER = `name: rust
title: Rust
description: Rust on the machine.
extends: linux
prepare: echo rust
`
const linux = () => parseProfile(LINUX, "sandboxes/linux/profile.yaml")
const layer = (more = "") => parseProfile(LAYER + more, "sandboxes/rust/profile.yaml", linux())

describe("extends", () => {
  it("takes every setting it leaves out from the profile it extends", () => {
    const parent = linux()
    const p = layer()
    for (const k of [
      "entrypoint",
      "privileged",
      "shell",
      "workdir",
      "resources",
      "nodes",
      "ports",
      "volumes",
      "mirror",
      "editor",
      "ready",
      "reset",
      "stop",
    ] as const)
      expect(p[k]).toEqual(parent[k])
    expect(p).toMatchObject({ name: "rust", title: "Rust", description: "Rust on the machine.", extends: "linux", prepare: "echo rust" })
    expect(p.base).toBeUndefined()
    expect(p.files).toBeUndefined()
  })
  it("keeps what it sets itself, key by key", () => {
    const p = layer(`nodes: { max: 1 }
resources: { memory: 3072 }
ready: { run: rustc --version }
reset: sandbox-reset && echo rust
ports: []
mirror: false
privileged: false
`)
    expect(p.nodes).toEqual({ default: 1, max: 1 })
    expect(p.resources).toEqual({ memory: 3072, cpus: 2 })
    expect(p.ready).toEqual({ run: "rustc --version", timeout: 90 })
    expect(p.reset).toBe("sandbox-reset && echo rust")
    expect(p.ports).toEqual([])
    expect(p.mirror).toBe(false)
    expect(p.privileged).toBe(false)
  })
  it("refuses a profile with both base and extends", () => {
    expect(() => layer("base: ubuntu:26.04\n")).toThrow('a profile has "base" or "extends", not both')
  })
  it("needs the profile it extends, parsed first", () => {
    expect(() => parseProfile(LAYER, "p.yaml")).toThrow('"extends: linux" needs the linux profile')
    expect(() => parseProfile(LAYER, "p.yaml", parseProfile(base, "p.yaml"))).toThrow('"extends: linux" needs the linux profile')
  })
  it("needs a base when it extends nothing", () => {
    expect(() => parseProfile(LINUX.replace(/^base: .*\n/m, ""), "p.yaml")).toThrow(/missing "base"/)
  })
  it("says which profile a file extends before it is parsed", () => {
    expect(profileExtends(LAYER, "p.yaml")).toBe("linux")
    expect(profileExtends(LINUX, "p.yaml")).toBeUndefined()
  })
})

describe("volumes", () => {
  it("keeps each path once, and has none unless it says so", () => {
    expect(parseProfile(`${base}volumes: [/var/lib/docker, /var/lib/docker, /srv/data]`, "p.yaml").volumes).toEqual(["/var/lib/docker", "/srv/data"])
    expect(parseProfile(base, "p.yaml").volumes).toEqual([])
  })
  for (const bad of ["/var/lib/docker", "[var/lib/docker]", "[/]", "[/var/lib/docker/]", "[5]"])
    it(`refuses volumes: ${bad}`, () => {
      expect(() => parseProfile(`${base}volumes: ${bad}`, "p.yaml")).toThrow('"volumes" must be a list of absolute paths, like [/var/lib/docker]')
    })
})
