/**
 * Turns course sources into the typed content model. Pure functions (no fs), so the
 * Vite plugin can run them at build time and tests can run them directly.
 *
 * Lesson format: Markdown with YAML frontmatter. Fenced blocks with these languages are
 * interactive and are parsed as YAML (quiz, command, task, exercise, checklist) or Markdown
 * (note, tip, warning, mistakes). A `figure` fence names a prebuilt Excalidraw figure;
 * legacy `diagram` fences still name diagram components.
 */
export { BLOCK_LANGS } from "./blocks"
export { compileCourse, moduleNumbers, RESERVED } from "./course"
export { ContentError } from "./errors"
export { compileExam } from "./exam"
export { expandIncludes } from "./includes"
export { compileChecklist, compileCommand, compileExercise, compileQuiz, compileTask } from "./items"
export { compileLesson, type LessonHead, lessonHead } from "./lesson"
export { courseResources, lessonLinks, resources } from "./resources"
export { expandModuleRefs } from "./refs"
export { mergeSandbox, type ProfileLimits, parseSandboxSpec } from "./sandbox"
