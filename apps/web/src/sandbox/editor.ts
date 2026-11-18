/** VS Code in node 1, for sandboxes whose profile has an editor */
import { useSyncExternalStore } from "react"

import type { SandboxInfo } from "@switchyard/kit/protocol"
import { browserStore, isRecord, readJson, type Store, writeJson } from "@/lib/stored"

export type EditorInfo = NonNullable<SandboxInfo["editor"]>

/**
 * The editor's address, on the runner at `base`, opening `folder` when given and `file`, an
 * absolute path in the sandbox, on top of it. The runner passes everything under the token on to
 * VS Code, so the editor is wherever the runner is.
 *
 * The token is the path's first part. The gate in front of VS Code checks it there and serves VS
 * Code under it, so the page needs no cookie, which a browser does not send a frame on another site.
 */
export function editorUrl(base: string, e: EditorInfo, folder?: string, file?: string): string {
  const q = new URLSearchParams()
  if (folder) q.set("folder", folder)
  // VS Code's welcome page would cover the files on every first load
  const payload = [["skipWelcome", "true"]]
  // The payload's openFile is URI.parse'd as given, with none of the fixing up the folder query
  // gets, so it carries the authority itself. VS Code takes its remote authority from the Host the
  // page was asked for, and the gate passes Host through, so that authority is this base's host.
  if (file) payload.push(["openFile", `vscode-remote://${new URL(base).host}${file}`])
  q.set("payload", JSON.stringify(payload))
  return `${base}/${e.token}/?${q}`
}

/**
 * What a `?path=` link opens. A path that ends in a slash, or whose last part has no extension, is
 * a folder for the editor to open; anything else is a file, opened on top of the folder the editor
 * already has. One query answers both, so a link names a path and nothing else.
 */
export function editorTarget(path: string): { folder?: string; file?: string } {
  const trimmed = path.replace(/\/+$/, "")
  const last = trimmed.split("/").pop() ?? ""
  return path.endsWith("/") || !last.includes(".") ? { folder: trimmed } : { file: path }
}

/** what the dock does with the editor */
export interface EditorView {
  /** the dock shows the editor rather than a terminal */
  shown: boolean
  /** the frame exists: it is made on first use, then kept behind the terminals */
  opened: boolean
  /** the folder the frame is on; none is VS Code's default, the lab folder */
  folder?: string
  /** a file the frame opens on top of the folder, absolute in the sandbox */
  file?: string
}

const KEY = "switchyard.editor"

/**
 * The view a reload opens on: always a terminal, which is where a lesson's commands run, and no
 * frame until the editor is picked. The folder and file it had are kept, so picking it goes back
 * to them.
 */
function savedView(store: Store): EditorView {
  const v = readJson(KEY, store)
  if (!isRecord(v)) return { shown: false, opened: false }
  return {
    shown: false,
    opened: false,
    ...(typeof v.folder === "string" && { folder: v.folder }),
    ...(typeof v.file === "string" && { file: v.file }),
  }
}

/** the view, its folder and file kept in `store` for the editor after a reload */
export function createEditorStore(store: Store = browserStore) {
  let view = savedView(store)
  const listeners = new Set<() => void>()
  const set = (next: EditorView) => {
    view = next
    writeJson(KEY, { folder: next.folder, file: next.file }, store)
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
    /** show the editor; a folder or a file moves the frame to it, none keeps the one it has */
    show(folder?: string, file?: string) {
      const next = { shown: true, opened: true, folder: folder ?? view.folder, file: file ?? view.file }
      if (!view.shown || next.folder !== view.folder || next.file !== view.file) set(next)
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

/** show the editor in the dock, on `folder` and `file` when given; the shell opens the dock if it is closed */
export function openEditor(folder?: string, file?: string) {
  editorStore.show(folder, file)
  window.dispatchEvent(new Event("switchyard:editor"))
}
