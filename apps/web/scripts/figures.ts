import { mkdir, readdir, readFile, writeFile } from "node:fs/promises"
import { basename, dirname, join, resolve } from "node:path"
import { pathToFileURL } from "node:url"
import { ContentError } from "../../../packages/kit/src/compiler/errors"
import { parseScene } from "../../../packages/kit/src/figures/scene"
import { renderSvg } from "../../../packages/kit/src/figures/svg"
import { convertDiagramFences, sceneFromSvg } from "./figure-helpers/migrate"

async function files(directory: string, extension: string): Promise<string[]> {
  const entries = await readdir(directory, { withFileTypes: true }).catch((error: NodeJS.ErrnoException) => {
    if (error.code === "ENOENT") return []
    throw error
  })
  const nested = await Promise.all(
    entries.map((entry) =>
      entry.isDirectory()
        ? files(join(directory, entry.name), extension)
        : entry.isFile() && entry.name.endsWith(extension) && !entry.name.includes(".sync-conflict-")
          ? [join(directory, entry.name)]
          : [],
    ),
  )
  return nested.flat().sort()
}
async function readOptional(file: string) {
  return readFile(file, "utf8").catch((error: NodeJS.ErrnoException) => {
    if (error.code === "ENOENT") return undefined
    throw error
  })
}

/** Plan all outputs before mutating files; migration never replaces an existing editor source. */
export async function runFigures(courseDirectories: string[], migrate = false) {
  const writes = new Map<string, string>()
  let generated = 0,
    migrated = 0
  for (const course of courseDirectories) {
    const figures = join(course, "figures")
    const scenes = new Map<string, string>()
    for (const file of await files(figures, ".excalidraw")) scenes.set(basename(file, ".excalidraw"), await readFile(file, "utf8"))
    if (migrate) {
      const requested = new Set<string>()
      for (const file of await files(join(course, "modules"), ".md")) {
        const original = await readFile(file, "utf8")
        const converted = convertDiagramFences(original)
        for (const name of converted.names) requested.add(name)
        if (original !== converted.markdown) {
          writes.set(file, converted.markdown)
          migrated += converted.names.length
        }
      }
      const missing = [...requested].filter((name) => !scenes.has(name)).sort()
      if (missing.length) {
        const [{ DIAGRAMS }, { createElement }, { renderToStaticMarkup }] = await Promise.all([
          import(pathToFileURL(join(course, "diagrams/registry.tsx")).href),
          import("react"),
          import("react-dom/server"),
        ])
        for (const name of missing) {
          const component = DIAGRAMS[name]
          if (!component) throw new ContentError(join(course, "diagrams/registry.tsx"), null, `Unknown diagram ${name}`)
          const scene = sceneFromSvg(renderToStaticMarkup(createElement(component)), name)
          const source = `${JSON.stringify(scene, null, 2)}\n`
          scenes.set(name, source)
          writes.set(join(figures, `${name}.excalidraw`), source)
        }
      }
    }
    for (const [name, source] of [...scenes].sort(([a], [b]) => a.localeCompare(b))) {
      const file = join(figures, `${name}.excalidraw`)
      const scene = parseScene(source, file)
      if (scene.customData.switchyard.id !== name) throw new ContentError(file, null, `Figure id must match filename: ${name}`)
      for (const theme of ["light", "dark"] as const) writes.set(join(figures, `${name}.${theme}.svg`), renderSvg(scene, theme))
      generated++
    }
  }
  let changed = 0
  for (const [file, contents] of writes) {
    if ((await readOptional(file)) === contents) continue
    await mkdir(dirname(file), { recursive: true })
    await writeFile(file, contents)
    changed++
  }
  return { generated, migrated, changed }
}

if (import.meta.main) {
  try {
    const args = process.argv.slice(2)
    if (args.some((arg) => arg !== "--migrate")) throw new Error("Usage: bun apps/web/scripts/figures.ts [--migrate]")
    const root = resolve(import.meta.dir, "../../..")
    const coursesRoot = join(root, "courses")
    const directories = (await readdir(coursesRoot, { withFileTypes: true }))
      .filter((entry) => entry.isDirectory())
      .map((entry) => join(coursesRoot, entry.name))
      .sort()
    const courses: string[] = []
    for (const directory of directories) if (await readOptional(join(directory, "course.yaml"))) courses.push(directory)
    const result = await runFigures(courses, args.includes("--migrate"))
    console.log(`Figures: ${result.generated} scenes, ${result.migrated} migrated references, ${result.changed} files updated.`)
  } catch (error) {
    console.error(error instanceof Error ? error.message : error)
    process.exitCode = 1
  }
}
