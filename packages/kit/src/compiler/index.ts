/**
 * Turns course sources into the typed content model. Pure functions (no fs), so the
 * Vite plugin can run them at build time and tests can run them directly.
 *
 * Lesson format: Markdown with YAML frontmatter. Fenced blocks with these languages are
 * interactive and are parsed as YAML (quiz, command, task, exercise) or Markdown
 * (note, tip, warning, mistakes). A `diagram` fence names a diagram component.
 */
export { compileCourse } from "./course"
export { ContentError } from "./errors"
export { compileExam } from "./exam"
export { expandIncludes } from "./includes"
export { compileCommand, compileExercise, compileQuiz, compileTask } from "./items"
export { compileLesson, lessonMinutes } from "./lesson"
export { courseResources, lessonLinks, resources } from "./resources"
