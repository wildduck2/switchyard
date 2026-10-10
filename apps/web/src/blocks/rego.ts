import type { StringStream } from "@codemirror/language"

const KEYWORDS = /^(package|import|default|as|not|with|some|every|in|if|contains|else)\b/
/** a rule or function head at the start of a line: allow if, decision :=, deny_msg contains, f(x) if */
const HEAD = /^[A-Za-z_]\w*(?=\s*(:=|=(?!=)|if\b|contains\b|\(|\[|\{))/

/**
 * A small Rego mode for build policies: comments, strings, numbers, keywords, rule heads and calls.
 *
 * This is the CodeMirror mode for the editable policy editor. Static code fences are coloured
 * by the compiler at build time, which bundles a real Rego grammar -- the TextMate grammar
 * that used to live beside this, hand-written because the browser highlighter shipped none,
 * went with it.
 */
export const rego = {
  name: "rego",
  token(stream: StringStream): string | null {
    if (stream.eatSpace()) return null
    if (stream.match("#")) {
      stream.skipToEnd()
      return "comment"
    }
    if (stream.match(/^"(?:[^"\\]|\\.)*"?/) || stream.match(/^`[^`]*`?/)) return "string"
    if (stream.match(/^\d+(\.\d+)?/)) return "number"
    if (stream.match(/^(true|false)\b/)) return "bool"
    if (stream.match(/^null\b/)) return "null"
    if (stream.match(KEYWORDS)) return "keyword"
    if (stream.sol() && stream.match(HEAD)) return "propertyName"
    if (stream.match(/^(input|data)\b/)) return "attributeName"
    if (stream.match(/^[A-Za-z_][\w.]*(?=\s*\()/)) return "variableName.standard"
    if (stream.match(/^[A-Za-z_]\w*/)) return "variableName"
    stream.next()
    return null
  },
}
