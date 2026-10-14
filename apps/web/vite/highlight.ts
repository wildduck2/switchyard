/**
 * Build-time syntax highlighting for the code fences in a lesson.
 *
 * Fences are highlighted here, once, instead of in the browser. The alternative was
 * shipping a highlighter and 11 grammars to every reader and colouring on each view,
 * which costs a first paint of uncoloured code and the CPU to fix it.
 *
 * Fences are found with the same markdown parser the page renders with, not a regex over
 * the source. The key a block is stored under has to be the exact `(lang, code)` pair
 * React hands the `pre` renderer, and only the parser agrees with itself about where a
 * fence ends -- an indented fence, a tilde fence, or four backticks wrapping three.
 */
import { compile } from "@gentleduck/md"
import { BLOCK_LANGS } from "@switchyard/kit/compiler"
import type { Code, Root } from "mdast"
import remarkGfm from "remark-gfm"
import remarkParse from "remark-parse"
import { unified } from "unified"
import { visit } from "unist-util-visit"

/**
 * Light and dark in one pass.
 *
 * `css-vars` puts both colours on each token as custom properties, so one DOM serves both
 * modes and the stylesheet picks between them. The pair is the closest bundled match to
 * the GitHub themes this used to load from Shiki; dmc's bundle has no GitHub theme, and an
 * unbundled name silently falls back to one theme for both modes.
 */
const THEME = { light: "OneHalfLight", dark: "OneHalfDark" } as const

/** The compiler's code for a theme name it does not have; its own enum calls it ThemeNotBundled. */
const THEME_NOT_BUNDLED = "TW005"

/**
 * Langs that are never code: a lesson block parsed by kit, or a transcript rendered as cards
 * per command. `BLOCK_LANGS` comes from kit rather than being listed again here -- the copy
 * that used to live here was missing `exercise`, and so compiled 126 of them as if they were
 * a programming language.
 */
const NOT_CODE: ReadonlySet<string> = new Set([...BLOCK_LANGS, "console", "shellsession"])

const parser = unified().use(remarkParse).use(remarkGfm)

/**
 * Stable key for a fence. Must match `highlightKey` in the browser exactly, so the two are
 * one 8-line function duplicated rather than a shared import: the client cannot load this
 * module, which pulls in the native compiler.
 */
export function highlightKey(lang: string, code: string): string {
  let h = 0x811c9dc5
  const s = `${lang}\u0000${code}`
  for (let i = 0; i < s.length; i++) {
    h ^= s.charCodeAt(i)
    h = Math.imul(h, 0x01000193)
  }
  return (h >>> 0).toString(36)
}

/** `{ key: html }` for every fence in `md`, empty for prose with no code in it. */
function fencesOf(md: string, into: Map<string, string>, cache: Map<string, string>) {
  let tree: Root
  try {
    tree = parser.parse(md) as Root
  } catch {
    // unparseable markdown is the content checker's problem, not the highlighter's
    return
  }
  visit(tree, "code", (node: Code) => {
    const lang = node.lang ?? ""
    if (NOT_CODE.has(lang)) return
    const code = node.value
    const key = highlightKey(lang, code)
    if (into.has(key)) return
    const hit = cache.get(key)
    if (hit !== undefined) {
      into.set(key, hit)
      return
    }
    const html = highlightOne(lang, code)
    if (html === null) return
    cache.set(key, html)
    into.set(key, html)
  })
}

/** The `<pre>` for one fence, or null when the compiler could not produce one. */
function highlightOne(lang: string, code: string): string | null {
  // the fence is rebuilt rather than the raw source reused, so the compiler sees exactly
  // the text the browser would have highlighted
  const fence = "`".repeat(Math.max(3, longestRun(code) + 1))
  const out = compile(`${fence}${lang}\n${code}\n${fence}\n`, {
    prettyCode: { theme: THEME, multiThemeStrategy: "css-vars" },
  })
  for (const d of out.diagnostics ?? []) {
    // TW005 is an unbundled theme name. It is only a warning, and highlighting carries on
    // against the first bundled theme for *both* modes -- so the output looks right until
    // someone switches to dark, which is late to find out. Failing the build is the point.
    if (d.severity === "error" || d.code === THEME_NOT_BUNDLED) {
      throw new Error(`highlighting a ${lang || "plain"} block: ${d.message}${d.help ? ` (${d.help})` : ""}`)
    }
  }
  const html = String(out.html ?? "")
  const pre = /<pre[\s\S]*<\/pre>/.exec(html)?.[0]
  if (!pre) return null

  // Keep it only if it actually coloured something. A language the compiler has no grammar
  // for still produces a `<pre>`, in one colour, which renders exactly like the plain
  // fallback already does -- so storing it would add bytes for no visible difference. This
  // is also what makes `text`, `plaintext` and any language added to a lesson before a
  // grammar exists for it cost nothing, with no list to maintain.
  const shades = new Set<string>()
  for (const m of pre.matchAll(/--dmc-light:(#[0-9A-Fa-f]{3,8})/g)) shades.add(m[1])
  return shades.size > 1 ? pre : null
}

/** Longest run of backticks in the code, so the fence that wraps it cannot be closed early. */
function longestRun(code: string): number {
  let best = 0
  for (const m of code.matchAll(/`+/g)) best = Math.max(best, m[0].length)
  return best
}

/**
 * Every highlighted fence in a compiled lesson or exam, keyed for lookup at render time.
 *
 * The record is walked rather than its markdown blocks read by name: fences also appear in
 * callouts, task bodies, checklist items and exam questions, and a block type added later
 * should not need this function edited to get highlighting.
 */
export function highlightsOf(data: unknown, cache: Map<string, string>): Record<string, string> {
  const out = new Map<string, string>()
  const seen = new Set<object>()
  const walk = (v: unknown) => {
    if (typeof v === "string") {
      if (v.includes("```") || v.includes("~~~")) fencesOf(v, out, cache)
      return
    }
    if (typeof v !== "object" || v === null) return
    // records are plain JSON, but a cycle here would hang the build rather than fail it
    if (seen.has(v)) return
    seen.add(v)
    for (const x of Array.isArray(v) ? v : Object.values(v)) walk(x)
  }
  walk(data)
  return Object.fromEntries(out)
}
