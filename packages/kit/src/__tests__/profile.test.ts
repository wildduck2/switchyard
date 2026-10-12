import { describe, expect, it } from "bun:test"

import { readProfiles } from "../../cli/fs"
import { ContentError } from "../compiler"
import { parsePorts, parseProfile } from "../profile"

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

describe("keys", () => {
  it("refuses a key it does not know, such as extends, which add-ons replaced", () => {
    expect(() => parseProfile(`${base}extends: linux\n`, "p.yaml")).toThrow('unknown key "extends"')
    expect(() => parseProfile(`${base}addons: [rust]\n`, "p.yaml")).toThrow('unknown key "addons"')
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
