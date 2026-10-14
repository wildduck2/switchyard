/** VS Code in node 1, for sandboxes whose profile has an editor */
import { useSyncExternalStore } from "react"

import type { SandboxInfo } from "@switchyard/kit/protocol"
import { browserStore, isRecord, readJson, type Store, writeJson } from "@/lib/stored"

export type EditorInfo = NonNullable<SandboxInfo["editor"]>

/**
 * The editor's address, on the runner at `base`, opening `folder` when given. The runner passes
 * everything under the token on to VS Code, so the editor is wherever the runner is.
 *
 * The token is the path's first part. The gate in front of VS Code checks it there and serves VS
 * Code under it, so the page needs no cookie, which a browser does not send a frame on another site.
 */
export function editorUrl(base: string, e: EditorInfo, folder?: string): string {
  const q = new URLSearchParams()
  if (folder) q.set("folder", folder)
  // VS Code's welcome page would cover the files on every first load
  q.set("payload", JSON.stringify([["skipWelcome", "true"]]))
  return `${base}/${e.token}/?${q}`
}

/** what the dock does with the editor */
export interface EditorView {
  /** the dock shows the editor rather than a terminal */
  shown: boolean
  /** the frame exists: it is made on first use, then kept behind the terminals */
  opened: boolean
  /** the folder the frame is on; none is VS Code's default, the lab folder */
  folder?: string
}

const KEY = "switchyard.editor"

/** the view a reload opens on: the editor or a terminal as the dock last showed, the frame made only to show it */
function savedView(store: Store): EditorView {
  const v = readJson(KEY, store)
  if (!isRecord(v) || typeof v.shown !== "boolean") return { shown: false, opened: false }
  return { shown: v.shown, opened: v.shown, ...(typeof v.folder === "string" && { folder: v.folder }) }
}

/** the view, kept in `store` so a reload shows what the dock showed */
export function createEditorStore(store: Store = browserStore) {
  let view = savedView(store)
  const listeners = new Set<() => void>()
  const set = (next: EditorView) => {
    view = next
    writeJson(KEY, { shown: next.shown, folder: next.folder }, store)
    for (const l of listeners) l()
  }
  return {
    get: () => view,
    subscribe(l: () => void) {
      listeners.add(l)
      return () => {
        listeners.delete(l)
      }
    },
    /** show the editor; a folder moves the frame to it, none keeps the one it has */
    show(folder?: string) {
      const next = { shown: true, opened: true, folder: folder ?? view.folder }
      if (!view.shown || next.folder !== view.folder) set(next)
    },
    /** back to the terminals; the editor stays as it was behind them */
    hide() {
      if (view.shown) set({ ...view, shown: false })
    },
  }
}

export const editorStore = createEditorStore()

export function useEditor(): EditorView {
  return useSyncExternalStore(editorStore.subscribe, editorStore.get)
}

/** show the editor in the dock, on `folder` when given; the shell opens the dock if it is closed */
export function openEditor(folder?: string) {
  editorStore.show(folder)
  window.dispatchEvent(new Event("switchyard:editor"))
}
