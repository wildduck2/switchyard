import { describe, expect, it } from "bun:test"
import { Glob } from "bun"

const FORBIDDEN = [/from "node:/, /from "bun"/, /\bBun\./, /from "react/, /\bdocument\./, /\bwindow\./]

describe("kit/src stays portable", () => {
  it("imports no node, Bun, React or DOM APIs", async () => {
    const root = `${import.meta.dir}/..`
    const bad: string[] = []
    for await (const f of new Glob("src/**/*.ts").scan({ cwd: root })) {
      const text = await Bun.file(`${root}/${f}`).text()
      for (const re of FORBIDDEN) if (re.test(text)) bad.push(`${f}: ${re}`)
    }
    expect(bad).toEqual([])
  })
})
