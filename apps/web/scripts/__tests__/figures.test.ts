import { expect, test } from "bun:test"
import { sceneFromSvg } from "../figure-helpers/migrate"

test("migration preserves existing edited scenes and regeneration leaves lesson sources alone", async () => {
  const { mkdtemp, mkdir, readFile, rm, writeFile } = await import("node:fs/promises")
  const { tmpdir } = await import("node:os")
  const { join } = await import("node:path")
  const { runFigures } = await import("../figures")
  const root = await mkdtemp(join(tmpdir(), "switchyard-figures-"))
  try {
    await mkdir(join(root, "modules"))
    await mkdir(join(root, "figures"))
    const original = JSON.stringify(
      sceneFromSvg(
        '<svg viewBox="0 0 100 80" aria-label="Edited by author"><rect x="10" y="10" width="40" height="30" class="fill-card stroke-border"/></svg>',
        "edited",
      ),
      null,
      4,
    )
    await writeFile(join(root, "figures/edited.excalidraw"), original)
    await writeFile(join(root, "modules/lesson.md"), "```diagram edited\nKeep this caption.\n```\n")
    await runFigures([root], true)
    expect(await readFile(join(root, "figures/edited.excalidraw"), "utf8")).toBe(original)
    expect(await readFile(join(root, "modules/lesson.md"), "utf8")).toBe("```figure edited\nKeep this caption.\n```\n")
    const first = await readFile(join(root, "figures/edited.dark.svg"), "utf8")
    await runFigures([root])
    expect(await readFile(join(root, "figures/edited.dark.svg"), "utf8")).toBe(first)
    expect(await readFile(join(root, "modules/lesson.md"), "utf8")).toBe("```figure edited\nKeep this caption.\n```\n")
  } finally {
    await rm(root, { recursive: true, force: true })
  }
})
