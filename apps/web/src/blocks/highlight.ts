/**
 * Syntax highlighting with Shiki, loaded on first use. Uses the JavaScript regex engine
 * (no WASM) and only the languages the courses need.
 */
import type { HighlighterCore } from "shiki/core"

import { regoGrammar } from "./rego"

const ALIASES: Record<string, string> = {
  sh: "shellscript",
  bash: "shellscript",
  shell: "shellscript",
  zsh: "shellscript",
  console: "shellsession",
  docker: "dockerfile",
  yml: "yaml",
  js: "javascript",
  ts: "javascript",
  py: "python",
  toml: "ini",
  env: "ini",
  conf: "ini",
}

const LANGS = ["shellscript", "shellsession", "dockerfile", "yaml", "json", "ini", "python", "javascript", "go", "hcl", "rego"]

let highlighter: Promise<HighlighterCore> | null = null

function load() {
  highlighter ??= (async () => {
    const [{ createHighlighterCore }, { createJavaScriptRegexEngine }] = await Promise.all([import("shiki/core"), import("shiki/engine/javascript")])
    return createHighlighterCore({
      engine: createJavaScriptRegexEngine(),
      themes: [import("shiki/themes/github-light.mjs"), import("shiki/themes/github-dark.mjs")],
      langs: [
        import("shiki/langs/shellscript.mjs"),
        import("shiki/langs/shellsession.mjs"),
        import("shiki/langs/dockerfile.mjs"),
        import("shiki/langs/yaml.mjs"),
        import("shiki/langs/json.mjs"),
        import("shiki/langs/ini.mjs"),
        import("shiki/langs/python.mjs"),
        import("shiki/langs/javascript.mjs"),
        import("shiki/langs/go.mjs"),
        import("shiki/langs/hcl.mjs"),
        regoGrammar,
      ],
    })
  })()
  return highlighter
}

export const langOf = (lang: string) => {
  const l = ALIASES[lang] ?? lang
  return LANGS.includes(l) ? l : null
}

/** HTML with light and dark colors as CSS variables (see .shiki rules in index.css) */
export async function highlight(code: string, lang: string): Promise<string | null> {
  const l = langOf(lang)
  if (!l) return null
  const h = await load()
  return h.codeToHtml(code, { lang: l, themes: { light: "github-light", dark: "github-dark" }, defaultColor: false })
}
