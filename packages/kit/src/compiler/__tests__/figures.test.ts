import { describe, expect, it } from "bun:test"
import { BLOCK_LANGS, compileLesson } from "../index"

const asset = { width: 760, height: 250, alt: "A client sends a request to the daemon", light: "figures/client.light.svg", dark: "figures/client.dark.svg" }
const lesson = (body: string) => `---\nid: hello\ntitle: Hello\n---\n${body}`
const resolveFigure = (name: string) => (name === "client" ? asset : undefined)

describe("figure fences", () => {
  it("resolves a static figure, preserving its caption and intrinsic size", () => {
    const result = compileLesson(lesson("Before\n```figure client\nA request.\n```\nAfter"), "hello.md", { resolveFigure })
    expect(result.blocks).toEqual([
      { kind: "markdown", md: "Before" },
      { kind: "figure", name: "client", caption: "A request.", figure: asset },
      { kind: "markdown", md: "After" },
    ])
    expect(BLOCK_LANGS.has("figure")).toBe(true)
  })

  it("rejects missing, unsafe and unresolved names at the source line", () => {
    for (const name of ["", "../client", "client extra", "Client"]) {
      expect(() => compileLesson(lesson(`\`\`\`figure ${name}\n\`\`\``), "hello.md", { resolveFigure })).toThrow(/hello.md:5:.*figure/)
    }
    expect(() => compileLesson(lesson("```figure missing\n```"), "hello.md", { resolveFigure })).toThrow(/hello.md:5: unknown figure "missing"/)
    expect(() => compileLesson(lesson("```figure client\n```"), "hello.md")).toThrow(/unknown figure/)
  })

  it("allows repeated figure references without confusing them with item ids", () => {
    expect(compileLesson(lesson("```figure client\n```\n```figure client\n```"), "hello.md", { resolveFigure }).blocks).toHaveLength(2)
  })

  it("keeps examples inside longer fences as code and supports tilde figure fences", () => {
    const result = compileLesson(lesson("````md\n```figure missing\n```\n````\n~~~figure client\n~~~"), "hello.md", { resolveFigure })
    expect(result.blocks.map((b) => b.kind)).toEqual(["markdown", "figure"])
  })
})
