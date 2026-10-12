import { describe, expect, it } from "bun:test"

import { parseAddon } from "../addon"

const DOCKER = `
name: docker
title: Docker
description: Docker Engine, Buildx and Compose in every node.
install: packages install docker-ce
remove: packages remove docker-ce
files: files/
ready: { run: "docker version --format '{{.Server.Version}}'", timeout: 90 }
reset: docker system prune -af
memory: 3072
`

describe("parseAddon", () => {
  it("reads every key", () => {
    expect(parseAddon(DOCKER, "a.yaml")).toEqual({
      name: "docker",
      title: "Docker",
      description: "Docker Engine, Buildx and Compose in every node.",
      install: "packages install docker-ce",
      remove: "packages remove docker-ce",
      files: "files/",
      ready: { run: "docker version --format '{{.Server.Version}}'", timeout: 90 },
      reset: "docker system prune -af",
      memory: 3072,
    })
  })
  it("leaves out what the file leaves out, and waits 60 seconds by default", () => {
    const a = parseAddon("name: rust\ntitle: Rust\ndescription: d\ninstall: x\nremove: y\nready: { run: rustc --version }\n", "a.yaml")
    expect(a).toEqual({ name: "rust", title: "Rust", description: "d", install: "x", remove: "y", ready: { run: "rustc --version", timeout: 60 } })
  })
  it("needs both scripts and a ready check", () => {
    expect(() => parseAddon(DOCKER.replace(/^remove:.*$/m, ""), "a.yaml")).toThrow('missing "remove"')
    expect(() => parseAddon(DOCKER.replace(/^install:.*$/m, ""), "a.yaml")).toThrow('missing "install"')
    expect(() => parseAddon(DOCKER.replace(/^ready:.*$/m, ""), "a.yaml")).toThrow('"ready" must be { run, timeout }')
  })
  it("refuses a key it does not know, at the top and in ready", () => {
    expect(() => parseAddon(`${DOCKER}requires: [linux]\n`, "a.yaml")).toThrow('unknown key "requires"')
    expect(() => parseAddon(DOCKER.replace("timeout: 90", "timeout: 90, every: 5"), "a.yaml")).toThrow('ready: unknown key "every"')
  })
  it("refuses a bad name, timeout or memory", () => {
    expect(() => parseAddon(DOCKER.replace("name: docker", "name: Docker"), "a.yaml")).toThrow("lowercase letters, digits and dashes")
    expect(() => parseAddon(DOCKER.replace("timeout: 90", "timeout: 0"), "a.yaml")).toThrow('"ready.timeout"')
    expect(() => parseAddon(DOCKER.replace("memory: 3072", "memory: 64"), "a.yaml")).toThrow('"memory"')
  })
})
