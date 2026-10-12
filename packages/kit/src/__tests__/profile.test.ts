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

describe("prepare", () => {
  const staged = (stages: string) => base.replace("prepare: apk add bash\n", `prepare:\n${stages}`)
  it("keeps one script as it is, and a list as stages in order, each with the files it copies in", () => {
    expect(parseProfile(base, "p.yaml").prepare).toBe("apk add bash")
    const p = parseProfile(
      staged("  - name: system\n    run: |\n      apt-get update\n  - name: editor\n    files: [usr/local/lib/sandbox/get, etc/vscode/]\n    run: get x\n"),
      "p.yaml",
    )
    expect(p.prepare).toEqual([
      { name: "system", run: "apt-get update", files: [] },
      { name: "editor", run: "get x", files: ["usr/local/lib/sandbox/get", "etc/vscode/"] },
    ])
  })
  for (const [bad, why] of [
    ["  []\n", "must list at least one stage"],
    ["  - run: x\n", "stage 1 must have a name of lowercase letters, digits and dashes"],
    ["  - name: System\n    run: x\n", "stage 1 must have a name of lowercase letters, digits and dashes"],
    ["  - name: a\n    run: x\n  - name: a\n    run: y\n", 'names the stage "a" twice'],
    ["  - name: a\n", 'stage "a" must have a script to run'],
    ["  - name: a\n    run: x\n    env: [A=1]\n", 'stage "a" has an unknown key "env"'],
    ["  - name: a\n    run: x\n    files: etc/motd\n", 'stage "a" must list its files as paths in the profile\'s files, like [usr/local/lib/sandbox/get]'],
    ["  - name: a\n    run: x\n    files: [/etc/motd]\n", 'stage "a" must list its files as paths in the profile\'s files, like [usr/local/lib/sandbox/get]'],
    ["  - name: a\n    run: x\n    files: [etc/../motd]\n", 'stage "a" must list its files as paths in the profile\'s files, like [usr/local/lib/sandbox/get]'],
    ["  - x\n", "stage 1 must be { name, run, files }"],
  ])
    it(`refuses ${why}`, () => {
      expect(() => parseProfile(staged(bad), "p.yaml")).toThrow(`"prepare" ${why}`)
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

describe("user", () => {
  const bare = base.replace("workdir: /root/lab\n", "")
  it("works as the account it names, in that account's home unless a workdir says otherwise", () => {
    const p = parseProfile(`${bare}user: learner`, "p.yaml")
    expect(p.user).toBe("learner")
    expect(p.workdir).toBe("/home/learner")
    expect(parseProfile(`${base}user: learner`, "p.yaml").workdir).toBe("/root/lab")
  })
  it("is root's without one", () => {
    const p = parseProfile(bare, "p.yaml")
    expect(p).not.toHaveProperty("user")
    expect(p.workdir).toBe("/root")
  })
  for (const bad of ["root", "Learner", "1learner", "[learner]", '"a b"', '""', "learner!"])
    it(`refuses user: ${bad}`, () => {
      expect(() => parseProfile(`${bare}user: ${bad}`, "p.yaml")).toThrow(/"user" must be an account name other than root/)
    })
})
