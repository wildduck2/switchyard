import { describe, expect, it } from "bun:test"
import { Glob } from "bun"

const FORBIDDEN = [/from "node:/, /from "bun"/, /\bBun\./, /from "react/, /\bdocument\./, /\bwindow\./]

describe("kit/src stays portable", () => {
  it("imports no node, Bun, React or DOM APIs", async () => {
    const root = `${import.meta.dir}/../..`
    const bad: string[] = []
    for await (const f of new Glob("src/**/*.ts").scan({ cwd: root })) {
      // tests run under Bun only; the rule is for the code the site and the runner import
      if (f.split("/").includes("__tests__")) continue
      const text = await Bun.file(`${root}/${f}`).text()
      for (const re of FORBIDDEN) if (re.test(text)) bad.push(`${f}: ${re}`)
    }
    expect(bad).toEqual([])
  })
})
