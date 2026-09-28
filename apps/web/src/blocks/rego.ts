import type { StringStream } from "@codemirror/language"
import type { LanguageRegistration } from "shiki/core"

const KEYWORDS = /^(package|import|default|as|not|with|some|every|in|if|contains|else)\b/
/** a rule or function head at the start of a line: allow if, decision :=, deny_msg contains, f(x) if */
const HEAD = /^[A-Za-z_]\w*(?=\s*(:=|=(?!=)|if\b|contains\b|\(|\[|\{))/

/** a small Rego mode for build policies: comments, strings, numbers, keywords, rule heads and calls */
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

/** the same, as a TextMate grammar for Shiki: it ships none for Rego */
export const regoGrammar: LanguageRegistration = {
  name: "rego",
  scopeName: "source.rego",
  repository: {},
  patterns: [
    { match: "#.*$", name: "comment.line.number-sign.rego" },
    { begin: '"', end: '"', name: "string.quoted.double.rego", patterns: [{ match: "\\\\.", name: "constant.character.escape.rego" }] },
    { begin: "`", end: "`", name: "string.quoted.other.raw.rego" },
    { match: "\\b(package|import|default|as|not|with|some|every|in|if|contains|else)\\b", name: "keyword.control.rego" },
    { match: "\\b(true|false|null)\\b", name: "constant.language.rego" },
    { match: "\\b\\d+(\\.\\d+)?\\b", name: "constant.numeric.rego" },
    { match: "^[A-Za-z_]\\w*(?=\\s*(:=|=(?!=)|if\\b|contains\\b|\\(|\\[|\\{))", name: "entity.name.function.rego" },
    { match: "\\b(input|data)\\b", name: "variable.language.rego" },
    { match: "\\b[A-Za-z_][\\w.]*(?=\\s*\\()", name: "support.function.rego" },
    { match: ":=|==|!=|<=|>=|=|<|>", name: "keyword.operator.rego" },
  ],
}
