import { expect, it } from "bun:test"

import { findRoot } from "@switchyard/kit/fs"

import { loadProfiles } from "../profiles"

const linux = () => {
  const lp = loadProfiles(findRoot(import.meta.dir)).get("linux")
  if (!lp) throw new Error("the linux profile is missing")
  return lp
}
const tools = () => {
  const a = linux().addons.find((x) => x.addon.name === "docker-tools")
  if (!a) throw new Error("the docker-tools add-on is missing")
  return a
}

it("offers the Docker course's tools as an add-on of the Linux machine", () => {
  const a = tools().addon
  expect(a.title).toBe("Docker course tools")
  expect(a.ready.run).toBe("trivy --version")
})

it("installs each tool at the version the lessons were captured with, every download checked", () => {
  const s = tools().addon.install
  for (const pin of [
    "trivy/releases/download/v0.74.0/",
    "notation/releases/download/v1.3.2/",
    "cosign/releases/download/v3.0.6/",
    "yq/releases/download/v4.53.3/",
    "dl.k8s.io/release/v1.36.1/",
    "go-containerregistry/releases/download/v0.21.6/",
    "oras/releases/download/v1.3.0/",
    "actionlint/releases/download/v1.7.12/",
    "act/releases/download/v0.2.89/",
    "kind/releases/download/v0.33.0/",
    "docker-rootless-extras-29.8.1.tgz",
    "docker-bench-security/archive/154869da6418089decf7e1ab0cfca0e1cdfc5c49",
    "testcontainers-4.15.0-py3-none-any.whl",
    "@devcontainers/cli/-/cli-0.89.0.tgz",
    "docker-model-plugin_1.2.6",
    "mcp-gateway/releases/download/v0.44.1/",
    "docker-agent/releases/download/v1.145.0/",
    "sandbox-kit-spec/releases/download/v3.0.0-m.6/",
  ])
    expect(`${pin} ${s.includes(pin)}`).toBe(`${pin} true`)
  // every download goes through get, which checks a SHA-256
  expect(s).not.toMatch(/curl [^|\n]*https:/)
  // and skopeo, which publishes no binaries, at Ubuntu's version, held
  expect(s).toContain("skopeo=1.21.0~pre1-2build1")
  expect(s).toContain("apt-mark hold skopeo")
})

it("puts back everything it installed when it is turned off", () => {
  const r = tools().addon.remove
  for (const p of [
    "/usr/local/bin/trivy",
    "/usr/local/bin/kind",
    "/opt/actions",
    "/opt/docker-bench-security",
    "/usr/local/libexec/docker/cli-plugins/docker-model",
    "/usr/local/lib/devcontainers-cli",
  ])
    expect(`${p} ${r.includes(p)}`).toBe(`${p} true`)
  expect(r).toContain("packages remove")
})
