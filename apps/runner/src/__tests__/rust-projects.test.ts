/**
 * The Rust add-on's own VS Code extension: what it tells rust-analyzer to load for the open folders,
 * and how it writes that into VS Code's machine settings
 */
import { describe, expect, it } from "bun:test"
import { createRequire } from "node:module"

type Linked =
  | string
  | { sysroot: string; sysroot_src: string; crates: { root_module: string; edition: string; deps: unknown[]; is_workspace_member: boolean }[] }
interface Projects {
  linkedProjects(manifests: string[], sources: string[], sysroot: string | null): Linked[]
  settingsWith(text: string, linked: Linked[]): string | null
}
const projects = createRequire(import.meta.url)(
  "../../../../sandboxes/linux/addons/rust/files/usr/local/lib/sandbox/rust-projects/extension/projects.js",
) as Projects

const SYSROOT = "/root/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu"
const KEY = "rust-analyzer.linkedProjects"

describe("what rust-analyzer loads", () => {
  // rust-analyzer looks for Cargo.toml in the folder and one folder down, and only as it starts
  it("lists a project however deep it is", () => {
    expect(projects.linkedProjects(["/root/lab/ch1/hello/Cargo.toml"], ["/root/lab/ch1/hello/src/main.rs"], SYSROOT)).toEqual([
      "/root/lab/ch1/hello/Cargo.toml",
    ])
  })

  it("lists a workspace once, by its root's manifest, whose cargo metadata covers its members", () => {
    const manifests = ["/root/lab/add/adder/Cargo.toml", "/root/lab/add/Cargo.toml", "/root/lab/add/add_one/Cargo.toml"]
    expect(projects.linkedProjects(manifests, ["/root/lab/add/adder/src/main.rs", "/root/lab/add/add_one/src/lib.rs"], SYSROOT)).toEqual([
      "/root/lab/add/Cargo.toml",
    ])
  })

  it("lists the .rs files no project holds as crates of their own, with the standard library, in rustc's default edition", () => {
    const linked = projects.linkedProjects(
      ["/root/lab/hello/Cargo.toml"],
      ["/root/lab/main.rs", "/root/lab/hello/src/main.rs", "/root/lab/notes/b.rs"],
      SYSROOT,
    )
    expect(linked).toEqual([
      "/root/lab/hello/Cargo.toml",
      {
        sysroot: SYSROOT,
        sysroot_src: `${SYSROOT}/lib/rustlib/src/rust/library`,
        crates: [
          { root_module: "/root/lab/main.rs", edition: "2015", deps: [], is_workspace_member: true },
          { root_module: "/root/lab/notes/b.rs", edition: "2015", deps: [], is_workspace_member: true },
        ],
      },
    ])
  })

  it("does not count a folder whose name only starts like a project's as inside it", () => {
    const linked = projects.linkedProjects(["/root/lab/hello/Cargo.toml"], ["/root/lab/hello2/main.rs"], SYSROOT)
    expect(linked[1]).toMatchObject({ crates: [{ root_module: "/root/lab/hello2/main.rs" }] })
  })

  it("leaves the lone files out with no toolchain to take the standard library from", () => {
    expect(projects.linkedProjects([], ["/root/lab/main.rs"], null)).toEqual([])
  })
})

describe("VS Code's machine settings", () => {
  const settings = `${JSON.stringify({ "editor.fontSize": 13, "rust-analyzer.check.command": "clippy" }, null, 2)}\n`

  it("take the list, and keep every other setting", () => {
    const next = projects.settingsWith(settings, ["/root/lab/hello/Cargo.toml"])
    expect(JSON.parse(next ?? "{}")).toEqual({ "editor.fontSize": 13, "rust-analyzer.check.command": "clippy", [KEY]: ["/root/lab/hello/Cargo.toml"] })
  })

  it("lose the list when there is nothing to load, so rust-analyzer looks on its own again", () => {
    const next = projects.settingsWith(projects.settingsWith(settings, ["/root/lab/hello/Cargo.toml"]) ?? "", [])
    expect(JSON.parse(next ?? "{}")).toEqual({ "editor.fontSize": 13, "rust-analyzer.check.command": "clippy" })
  })

  it("are not written again when they already have the list", () => {
    expect(projects.settingsWith(settings, [])).toBeNull()
    expect(projects.settingsWith(projects.settingsWith(settings, ["/root/lab/a/Cargo.toml"]) ?? "", ["/root/lab/a/Cargo.toml"])).toBeNull()
  })

  it("are left alone when they are not JSON", () => {
    expect(projects.settingsWith("{ // a comment\n}", ["/root/lab/a/Cargo.toml"])).toBeNull()
  })
})
