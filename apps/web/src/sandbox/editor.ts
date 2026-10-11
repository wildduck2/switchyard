/** VS Code in node 1, for sandboxes whose profile has an editor */

/** the editor's address on the learner's machine, opening `folder` when given */
export function editorUrl(e: { port: number; token: string }, folder?: string): string {
  const u = new URL(`http://127.0.0.1:${e.port}/`)
  u.searchParams.set("tkn", e.token)
  if (folder) u.searchParams.set("folder", folder)
  return u.href
}

/** ask the sandbox dock to show the editor, on `folder` when given */
export function openEditor(folder?: string) {
  window.dispatchEvent(new CustomEvent("switchyard:editor", { detail: { folder } }))
}
