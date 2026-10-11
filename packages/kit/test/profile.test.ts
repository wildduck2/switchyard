import { describe, expect, it } from "bun:test"

import { readProfiles } from "../cli/fs"
import { ContentError } from "../src/compiler"
import { parsePorts, parseProfile } from "../src/profile"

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
    const p = readProfiles(`${import.meta.dir}/../../..`).get("docker")
    expect(p?.nodes.max).toBe(3)
    expect(p?.entrypoint).toEqual(["/usr/local/bin/sandbox-dockerd", "supervise"])
    expect(p?.mirror).toBe(true)
  })
})

describe("editor", () => {
  it("reads the editor's port", () => {
    expect(parseProfile(`${base}ports: [8080-8089]\neditor: { port: 8090 }`, "p.yaml").editor).toEqual({ port: 8090 })
  })
  it("has no editor unless it says so", () => {
    expect(parseProfile(base, "p.yaml").editor).toBeUndefined()
  })
  it("refuses a port that ports already publishes", () => {
    expect(() => parseProfile(`${base}ports: [8080-8090]\neditor: { port: 8090 }`, "p.yaml")).toThrow('"editor.port" 8090 is also in "ports"')
  })
  for (const bad of ["{ port: 0 }", "{ port: 70000 }", "{ port: 80.5 }", "{}", "8090"])
    it(`refuses editor: ${bad}`, () => {
      expect(() => parseProfile(`${base}editor: ${bad}`, "p.yaml")).toThrow('"editor" must be { port: N }')
    })
})
