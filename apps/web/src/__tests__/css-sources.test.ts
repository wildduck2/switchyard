import { describe, expect, it } from "bun:test"
import { readFileSync, statSync } from "node:fs"
import { join } from "node:path"

const SRC = join(import.meta.dir, "..")

describe("index.css @source", () => {
  // Tailwind scans a plain path as a folder and a glob for the files it matches; a glob that
  // matches only folders scans nothing, and every class used only there is silently left out
  it("names a folder, or a glob that matches files", async () => {
    const sources = [...readFileSync(join(SRC, "index.css"), "utf8").matchAll(/^@source "([^"]+)";/gm)].map((m) => m[1])
    expect(sources.length).toBeGreaterThan(0)
    for (const s of sources) {
      if (!/[*?{[]/.test(s)) {
        expect({ s, folder: statSync(join(SRC, s)).isDirectory() }).toEqual({ s, folder: true })
        continue
      }
      const files = [...new Bun.Glob(s.replace(/^(\.\.\/)+/, "")).scanSync({ cwd: join(SRC, s.match(/^(\.\.\/)*/)?.[0] ?? "") })]
      expect({ s, files: files.length > 0 }).toEqual({ s, files: true })
    }
  })
})
