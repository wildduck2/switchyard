import { describe, expect, it } from "bun:test"
import { isValidElement, type ReactElement, type ReactNode } from "react"
import { renderToStaticMarkup } from "react-dom/server"
import ReactMarkdown from "react-markdown"
import remarkGfm from "remark-gfm"

import { highlightsOf, highlightKey as serverKey } from "../../../vite/highlight.ts"
import { highlightKey } from "../highlight"

/**
 * What `markdown.tsx` derives in its `pre` renderer, captured without mounting the real
 * `CodeBlock`: that pulls in the sandbox store, which has no server snapshot. The two lines
 * below are copied from it deliberately -- they are the half of the key the page computes,
 * so a test that recomputed them its own way would not be testing anything.
 */
function fencesAsRendered(md: string): { lang: string; code: string }[] {
  const seen: { lang: string; code: string }[] = []
  renderToStaticMarkup(
    <ReactMarkdown
      remarkPlugins={[remarkGfm]}
      components={{
        pre: ({ children }) => {
          const el = isValidElement(children) ? (children as ReactElement<{ className?: string; children?: ReactNode }>) : null
          const lang = /language-([\w-]+)/.exec(el?.props.className ?? "")?.[1] ?? ""
          const code = String(el?.props.children ?? "").replace(/\n$/, "")
          seen.push({ lang, code })
          return null
        },
      }}
    >
      {md}
    </ReactMarkdown>,
  )
  return seen
}

/**
 * The two halves of the key have to agree or every block silently renders as plain text:
 * the build writes a map the page then fails to look anything up in, with nothing to show
 * that it happened. These tests run the real plugin extraction against the real renderer.
 */
describe("build-time highlighting", () => {
  const cache = new Map<string, string>()

  it("computes the same key on both sides", () => {
    for (const [lang, code] of [
      ["sh", "docker ps"],
      ["", "no language"],
      ["yaml", "services:\n  web:\n    image: nginx"],
      ["dockerfile", "FROM alpine\nRUN echo 'hi'"],
      ["sh", "echo éü中文 \u{1F600}"],
    ] as const) {
      expect(highlightKey(lang, code)).toBe(serverKey(lang, code))
    }
  })

  it("keys every fence the renderer asks for", () => {
    // the exact seam: the plugin keys off the parsed fence, the page keys off what React
    // hands the `pre` renderer, and nothing checks the two unless this does
    const md = [
      "Intro.",
      "",
      "```sh",
      "docker run --rm -it alpine sh",
      "```",
      "",
      '```yaml title="compose.yaml"',
      "services:",
      "  web:",
      "    image: nginx:alpine",
      "```",
      "",
      "    an indented block, which is code with no language",
      "",
      "~~~dockerfile",
      "FROM alpine",
      "~~~",
      "",
      "Outro with `inline code` that is not a block.",
    ].join("\n")

    const map = highlightsOf({ md }, cache)
    const asked = fencesAsRendered(md)
    expect(asked.length).toBeGreaterThan(3)

    for (const { lang, code } of asked) {
      // an indented block has no language and no highlighting to look up
      if (!lang) continue
      const key = highlightKey(lang, code)
      expect(map[key], `no highlight for the ${lang} block the page asked for`).toBeTruthy()
      expect(map[key]).toContain("--dmc-light")
    }
    // the first highlight loads the grammars and the two themes, which is 15 seconds on a CI
    // runner against the 5 a test is given by default
  }, 120_000)

  it("picks two different themes, not one theme twice", () => {
    // an unbundled theme name falls back silently, which renders dark mode in light colours
    const map = highlightsOf({ md: "```sh\nexport PATH=/usr/local/bin:$PATH\n```" }, cache)
    const html = Object.values(map)[0]
    const light = /--dmc-light:(#[0-9A-Fa-f]{6})/.exec(html)?.[1]
    const dark = /--dmc-dark:(#[0-9A-Fa-f]{6})/.exec(html)?.[1]
    expect(light).toBeTruthy()
    expect(dark).toBeTruthy()
    expect(dark).not.toBe(light)
  })

  it("highlights a fence inside a callout, not just a bare markdown block", () => {
    // fences live in callouts, task bodies and exam questions too, which is why the
    // extraction walks the whole record instead of reading known fields
    const record = { blocks: [{ kind: "callout", tone: "tip", md: "Try:\n\n```sh\ndocker version\n```" }] }
    expect(Object.keys(highlightsOf(record, cache))).toHaveLength(1)
  })

  it("stores nothing for a language it has no grammar for", () => {
    // a plain `<pre>` in one colour renders exactly like the fallback, so keeping it would
    // be bytes for no visible difference -- and it means a new language costs nothing until
    // a grammar for it exists
    expect(highlightsOf({ md: "```text\njust words, no syntax\n```" }, cache)).toEqual({})
    expect(highlightsOf({ md: "```plaintext\nalso words\n```" }, cache)).toEqual({})
    // and a language it does know still gets stored
    expect(Object.keys(highlightsOf({ md: "```go\nfunc main() {}\n```" }, cache))).toHaveLength(1)
  })

  it("leaves the blocks that are not code alone", () => {
    // these langs are lesson blocks that kit parses; a console transcript is rendered as
    // cards per command and never highlighted as one lump
    const record = {
      a: "```quiz\nid: q\n```",
      b: "```console\n$ docker ps\nCONTAINER ID\n```",
      c: "```task\nid: t\n```",
      // the one the hand-written copy of this list was missing
      d: "```exercise\nid: e\n```",
      e: "```checklist\nid: c\n```",
      f: "```diagram container-vs-vm\n```",
      g: "```tip A heading\nBe careful.\n```",
    }
    expect(highlightsOf(record, cache)).toEqual({})
  })

  it("has no entry to find when a lesson was compiled without the plugin", () => {
    // `useHighlighted` returns null for a missing key and `CodeBlock` renders a plain
    // <pre>, so content built by `switchyard check` still shows correctly-spaced code
    const map = highlightsOf({ md: "prose only, no fences" }, cache)
    expect(map).toEqual({})
    expect(map[highlightKey("sh", "docker ps")]).toBeUndefined()
  })

  it("survives a fence that contains backticks", () => {
    // the wrapper fence is widened past the longest run inside, or the block ends early
    // and the compiler sees truncated code
    const code = 'echo "```not the end```"'
    const map = highlightsOf({ md: "````sh\n" + code + "\n````" }, cache)
    expect(Object.keys(map)).toHaveLength(1)
    expect(map[highlightKey("sh", code)]).toContain("--dmc-light")
  })
})
