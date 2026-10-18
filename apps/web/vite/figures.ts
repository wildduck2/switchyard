import path from "node:path"
import { type BuildEnv, buildLesson, type CourseSource, type Fs } from "@switchyard/kit/build"
import type { Exam, Lesson } from "@switchyard/kit/types"

export function hasLegacyDiagrams(source: CourseSource, fs: Fs, env: BuildEnv): boolean {
  return [...source.lessons.keys()].some((key) => buildLesson(source, key, fs, env).blocks.some((block) => block.kind === "diagram"))
}

/** Import committed SVGs as files so Vite supplies hashed URLs and honors its base path. */
export function lessonModule(data: Lesson | Exam, courseDir: string): string {
  const imports: string[] = []
  const assignments: string[] = []
  if ("blocks" in data) {
    data.blocks.forEach((block, index) => {
      if (block.kind !== "figure") return
      for (const theme of ["light", "dark"] as const) {
        const name = `figure${index}${theme}`
        const file = `${path.join(courseDir, block.figure[theme])}?url&no-inline`
        imports.push(`import ${name} from ${JSON.stringify(file)}`)
        assignments.push(`content.blocks[${index}].figure.${theme} = ${name}`)
      }
    })
  }
  return [...imports, `const content = ${JSON.stringify(data)}`, ...assignments, "export default content"].join("\n")
}
