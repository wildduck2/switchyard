import fs from "node:fs/promises"
import os from "node:os"
import path from "node:path"
import { expect, it } from "bun:test"
import { build } from "vite"
import type { Lesson } from "@switchyard/kit/types"
import { type Fs, readOutline } from "@switchyard/kit/build"
import { hasLegacyDiagrams, lessonModule } from "../figures"

it("loads legacy registries for included diagrams and skips fenced documentation examples", () => {
  const files: Record<string, string> = {
    "course.yaml":
      "id: demo\ntitle: Demo\nicon: docker\nsandbox: none\nmodules:\n  - id: one\n    title: One\n    lessons:\n      - { id: hello, title: Hello }\n",
    "diagrams/names.json": '["example"]',
    "modules/one/hello.md": "---\nid: hello\ntitle: Hello\n---\n@include shared/diagram.txt\n",
    "modules/one/shared/diagram.txt": "```diagram example\n```",
  }
  const env = { folder: "demo", prefix: "courses/demo", profiles: new Map() }
  const fs: Fs = { files: () => Object.keys(files), read: (name) => files[name] }
  expect(hasLegacyDiagrams(readOutline(fs, env), fs, env)).toBe(true)
  files["modules/one/hello.md"] = "---\nid: hello\ntitle: Hello\n---\n````md\n```diagram example\n```\n````"
  expect(hasLegacyDiagrams(readOutline(fs, env), fs, env)).toBe(false)
})

it("emits static SVG files and resolves their URLs under the configured deployment base", async () => {
  const root = await fs.mkdtemp(path.join(os.tmpdir(), "switchyard-figure-bundle-"))
  try {
    await fs.mkdir(path.join(root, "figures"))
    for (const theme of ["light", "dark"]) {
      await fs.writeFile(
        path.join(root, `figures/example.${theme}.svg`),
        `<svg xmlns="http://www.w3.org/2000/svg" width="20" height="10"><title>${theme}</title></svg>`,
      )
    }
    const lesson: Lesson = {
      id: "hello",
      title: "Hello",
      summary: "",
      minutes: 1,
      objectives: [],
      sources: [],
      resources: [],
      blocks: [
        {
          kind: "figure",
          name: "example",
          figure: { width: 20, height: 10, alt: "Example", light: "figures/example.light.svg", dark: "figures/example.dark.svg" },
        },
      ],
    }
    const entry = path.join(root, "entry.js")
    await fs.writeFile(entry, lessonModule(lesson, root))
    const result = await build({
      configFile: false,
      root,
      base: "/preview/",
      logLevel: "silent",
      build: { write: false, minify: false, rolldownOptions: { input: entry, preserveEntrySignatures: "strict" } },
    })
    const bundle = Array.isArray(result) ? result[0] : result
    if (!("output" in bundle)) throw new Error("Expected a build result")
    expect(bundle.output.filter((f) => f.type === "asset" && f.fileName.endsWith(".svg"))).toHaveLength(2)
    const chunk = bundle.output.find((f) => f.type === "chunk" && f.isEntry)
    if (chunk?.type !== "chunk") throw new Error("Missing entry chunk")
    const output = path.join(root, "output.mjs")
    await fs.writeFile(output, chunk.code)
    const compiled = (await import(output)).default as Lesson
    expect(compiled.blocks[0]).toMatchObject({
      kind: "figure",
      figure: {
        width: 20,
        height: 10,
        alt: "Example",
        light: expect.stringMatching(/^\/preview\/assets\/.*\.svg$/),
        dark: expect.stringMatching(/^\/preview\/assets\/.*\.svg$/),
      },
    })
  } finally {
    await fs.rm(root, { recursive: true, force: true })
  }
})
