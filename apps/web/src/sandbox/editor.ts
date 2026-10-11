/** ask the sandbox dock to show the editor, on `folder` when given */
export function openEditor(folder?: string) {
  window.dispatchEvent(new CustomEvent("switchyard:editor", { detail: { folder } }))
}
