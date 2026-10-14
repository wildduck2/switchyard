/** a content problem, reported as "file:line: message" */
export class ContentError extends Error {
  constructor(file: string, line: number | null, msg: string) {
    super(`${file}${line ? `:${line}` : ""}: ${msg}`)
    this.name = "ContentError"
  }
}
