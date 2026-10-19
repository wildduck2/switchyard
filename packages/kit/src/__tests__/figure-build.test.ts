import { describe, expect, it } from "bun:test"
import { buildLesson, checkCourse, type Fs, readOutline } from "../build"
import { parseScene } from "../figures/scene"
import { renderSvg } from "../figures/svg"

const env = { folder: "demo", prefix: "courses/demo", profiles: new Map() }
const metadata = { id: "example", width: 200, height: 120, alt: "Example figure" }
const scene = JSON.stringify({
  type: "excalidraw",
  version: 2,
  source: "switchyard",
  elements: [],
  appState: {},
  files: {},
  customData: { switchyard: metadata },
})
function fixture() {
  const files: Record<string, string> = {
    "course.yaml":
      "id: demo\ntitle: Demo\nicon: docker\nsandbox: none\nmodules:\n  - id: one\n    title: One\n    lessons:\n      - { id: hello, title: Hello }\n",
    "modules/one/hello.md": "---\nid: hello\ntitle: Hello\n---\n```figure example\nA caption\n```\n",
    "figures/example.excalidraw": scene,
    "figures/example.light.svg": renderSvg(parseScene(scene, "fixture"), "light"),
    "figures/example.dark.svg": renderSvg(parseScene(scene, "fixture"), "dark"),
  }
  const fs: Fs = {
    files: () => Object.keys(files),
    read: (name) => {
      if (!(name in files)) throw new Error("missing")
      return files[name]
    },
  }
  return { files, fs }
}

describe("building committed figures", () => {
  it("resolves figure metadata and tracks the scene and both images as build dependencies", () => {
    const { fs } = fixture()
    const seen: string[] = []
    const lesson = buildLesson(readOutline(fs, env), "one/hello", fs, env, seen)
    expect(lesson.blocks[0]).toEqual({
      kind: "figure",
      name: "example",
      caption: "A caption",
      figure: { width: 200, height: 120, alt: "Example figure", light: "figures/example.light.svg", dark: "figures/example.dark.svg" },
    })
    expect(seen).toEqual(["figures/example.excalidraw", "figures/example.light.svg", "figures/example.dark.svg"])
    expect(checkCourse(fs, env).errors).toEqual([])
  })

  it("rejects a missing referenced id at its lesson line", () => {
    const { files, fs } = fixture()
    files["modules/one/hello.md"] = files["modules/one/hello.md"].replace("figure example", "figure missing")
    expect(checkCourse(fs, env).errors).toContainEqual(expect.stringMatching(/hello.md:5: unknown figure "missing"/))
  })

  it("rejects missing SVGs, malformed scenes, stale exports and mismatched ids", () => {
    const cases: [string, string | undefined, RegExp][] = [
      ["figures/example.light.svg", undefined, /example.light.svg: file not found/],
      ["figures/example.excalidraw", "{", /example.excalidraw:.*JSON/],
      ["figures/example.dark.svg", "<svg/>", /example.dark.svg:.*out of date/],
      ["figures/example.excalidraw", scene.replace('"Example figure"', '"Updated description"'), /out of date/],
      ["figures/example.excalidraw", scene.replace('"id":"example"', '"id":"other"'), /id.*must match/],
    ]
    for (const [file, value, error] of cases) {
      const { files, fs } = fixture()
      if (value === undefined) delete files[file]
      else files[file] = value
      expect(checkCourse(fs, env).errors.join("\n")).toMatch(error)
    }
  })

  it("validates unreferenced scenes as well as referenced ones", () => {
    const { files, fs } = fixture()
    files["modules/one/hello.md"] = "---\nid: hello\ntitle: Hello\n---\nPlain text\n"
    files["figures/example.dark.svg"] = "<svg/>"
    expect(checkCourse(fs, env).errors).toContainEqual(expect.stringMatching(/example.dark.svg:.*out of date/))
  })

  it("reports a scene with an invalid filename rather than skipping its validation", () => {
    const { files, fs } = fixture()
    files["figures/Bad.excalidraw"] = scene
    expect(checkCourse(fs, env).errors.join("\n")).toMatch(/figures\/Bad.excalidraw:.*filename/)
  })
})
