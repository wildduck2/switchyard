import { describe, expect, it } from "bun:test"

import { memoryStore } from "@/lib/__tests__/memory-store"
import { draftOf, saveDraft } from "../drafts"

describe("an exercise's draft", () => {
  it("is what the learner last had in the editor, across reloads", () => {
    const s = memoryStore()
    saveDraft("rust/ownership/borrowing/ex1", "fn main() {\n    let s = 1;\n}\n", s)
    expect(draftOf("rust/ownership/borrowing/ex1", s)).toBe("fn main() {\n    let s = 1;\n}\n")
  })

  it("is kept per exercise: writing one keeps the others", () => {
    const s = memoryStore()
    saveDraft("rust/ownership/borrowing/ex1", "one", s)
    saveDraft("rust/ownership/borrowing/ex2", "two", s)
    saveDraft("rust/ownership/borrowing/ex1", "one again", s)
    expect(draftOf("rust/ownership/borrowing/ex1", s)).toBe("one again")
    expect(draftOf("rust/ownership/borrowing/ex2", s)).toBe("two")
  })

  it("is nothing for an exercise never typed in, or when what was kept does not read", () => {
    const s = memoryStore()
    expect(draftOf("rust/ownership/borrowing/ex1", s)).toBeNull()
    for (const bad of ["{oops", "null", "[]", JSON.stringify({ "rust/ownership/borrowing/ex1": 5 })]) {
      s.map.set("switchyard.drafts", bad)
      expect(draftOf("rust/ownership/borrowing/ex1", s)).toBeNull()
    }
  })

  it("starts the drafts afresh when what was kept does not read", () => {
    const s = memoryStore()
    s.map.set("switchyard.drafts", "{oops")
    saveDraft("rust/ownership/borrowing/ex1", "one", s)
    expect(draftOf("rust/ownership/borrowing/ex1", s)).toBe("one")
  })
})
