import type { StringStream } from "@codemirror/language"

interface State {
  comment: boolean
}

/** a small HCL mode for Bake files: comments, strings, numbers, booleans, block types and attribute names */
export const hcl = {
  name: "hcl",
  startState: (): State => ({ comment: false }),
  token(stream: StringStream, state: State): string | null {
    if (state.comment) {
      if (stream.skipTo("*/")) {
        stream.next()
        stream.next()
        state.comment = false
      } else stream.skipToEnd()
      return "comment"
    }
    if (stream.eatSpace()) return null
    if (stream.match("#") || stream.match("//")) {
      stream.skipToEnd()
      return "comment"
    }
    if (stream.match("/*")) {
      state.comment = true
      return "comment"
    }
    if (stream.match(/^"(?:[^"\\]|\\.)*"?/)) return "string"
    if (stream.match(/^\d+(\.\d+)?/)) return "number"
    if (stream.match(/^(true|false)\b/)) return "bool"
    if (stream.match(/^null\b/)) return "null"
    if (stream.match(/^[A-Za-z_][\w-]*/)) {
      if (stream.match(/^\s*=(?!=)/, false)) return "propertyName"
      if (stream.match(/^\s*\(/, false)) return "variableName.standard"
      if (stream.match(/^\s*("|\{)/, false)) return "keyword"
      return "variableName"
    }
    stream.next()
    return null
  },
}
