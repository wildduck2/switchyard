import { describe, expect, it } from "bun:test"
import { LanguageSupport } from "@codemirror/language"

import { language } from "../code-editor"

describe("language", () => {
  it("highlights Rust", () => {
    for (const l of ["rust", "rs"]) {
      const ext = language(l)
      expect(ext).toBeInstanceOf(LanguageSupport)
      expect((ext as LanguageSupport).language.name).toBe("rust")
    }
  })
})
