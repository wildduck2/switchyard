# Study Layer -- Slice 1 Implementation Plan (store, popup, editor, notes)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A personal, browser-saved notes feature for `apps/web`: a draggable, collapsible, context-aware popup with a text-only ported-TipTap rich editor, a note per lesson plus one global note, keyed course/module/lesson and migrated across content renames.

**Architecture:** A `useSyncExternalStore` module mirroring `src/progress/store.ts` holds the data under `localStorage` key `switchyard.study.v1`. A pure `studyContext(route)` turns the current hash route into a lesson/scope/overview mode. One `<StudyPopup>` mounted once in `app.tsx` reads both and shows the right surface; its editor is a text-only port of the Discord TipTap editor, lazy-loaded on first open, storing the editor's JSON (not markdown) plus a derived plaintext excerpt.

**Tech Stack:** React 19.3, TypeScript ~5.9, Vite 8, Tailwind v4, `@gentleduck/*` + `lucide-react`, `motion` v13 (drag), TipTap v3 (`@tiptap/core`, `@tiptap/pm`, `@tiptap/react` ^3.28, `lowlight` ^3.3) ported from `discord/apps/client/src/modules/rich-text`. Tests: `bun:test`; pure logic unit-tested; components via `renderToStaticMarkup` from `react-dom/server`.

**Spec:** `docs/superpowers/specs/2026-12-04-study-layer-design.md`

## Global Constraints

- `apps/web` only. React **19.3**, TS ~5.9, path alias `@/* -> src/*`, `<StrictMode>`. No SSR at runtime (but tests SSR components to a string).
- Persistence: `localStorage` only, mirroring `src/progress/store.ts` exactly (its own `try/catch` raw read/write, module-level `state`/`listeners`, `storage`-event cross-tab sync, `useSyncExternalStore` + `shallowEqual`). **No new state library.**
- Single storage key: `switchyard.study.v1`. Store the editor's **TipTap JSON**, never markdown. No `tiptap-markdown`, `rehype-raw`, or `rehype-sanitize`.
- Editor is **text-only**: no emoji, stickers, images, media, @mentions, #channels, presence, or chat keymaps. Port only marks, the markdown-live-* input system, the code-fence/lowlight suite, text/hard-break nodes, spoiler, and the selection toolbar.
- Rename migration lives entirely in the study store via `resolveLesson`/`resolveModule` (already exported from `@switchyard/kit/aliases`); `aliasMap` and `known` come from `@/content`. **No change to `@switchyard/kit`.**
- Mounted once in `src/app/app.tsx`; the editor chunk is lazy-loaded (`React.lazy`) so it is not in the first paint.
- Tests live in a `__tests__/` folder beside the code (repo convention). Components are tested with `renderToStaticMarkup`, not a DOM harness (none is configured). Commit messages: plain, no attribution trailer.

## Review Focus

- **Popup dragged off-screen / lost.** A dragged card must stay reachable within the viewport. -> Task 6 view test asserts the clamp class/props; drag itself verified manually (Task 7).
- **Rename migration must not clobber.** A note under an old id must move to the new id only when the new id has no note. -> Task 1 test "an old-id note does not overwrite a note already saved under the new id".
- **Blocked / full storage.** A failed write is swallowed (session-only), never thrown. -> Task 1 test "a write survives a throwing storage" (inject a store whose set throws).
- **StrictMode double-invoke.** The `storage` listener and initial load register once at module scope (as in `progress/store.ts`), not per-mount, so double-mount does not double-fire. -> Task 1 structural mirror; Task 7 manual check that one popup renders.
- **Cross-tab edit.** A note saved in one tab appears in another via the `storage` event. -> Task 1 covers `loadStudy` of an incoming value; end-to-end is manual (Task 7).

---

## Task 1: Study store, persistence, notes + ui mutators, rename migration

**Files:**
- Create: `apps/web/src/study/store.ts`
- Test: `apps/web/src/study/__tests__/store.test.ts`

**Interfaces:**
- Produces:
  - `interface Note { json: unknown; text: string; updatedAt: number }`
  - `interface Bookmark { id: string; course: string; module: string; lesson: string; anchorId: string | null; label: string; createdAt: number }`
  - `interface Highlight { id: string; quote: string; prefix: string; suffix: string; color: string; createdAt: number }`
  - `interface UiState { pos: { x: number; y: number } | null; collapsed: boolean; lastTab?: string }`
  - `interface Study { v: 1; notes: { global: Note | null; byLesson: Record<string, Note> }; bookmarks: Bookmark[]; highlights: Record<string, Highlight[]>; ui: UiState }`
  - `function loadStudy(raw: string | null, map: AliasMap): Study`
  - `function initStudy(map: AliasMap): void`
  - `function useStudy<T>(select: (s: Study) => T): T`
  - `const study = { get, setNote(lessonKey, json, text), deleteNote(lessonKey), setGlobalNote(json, text), setPos(pos), setCollapsed(c), clear }`
  - `const emptyStudy = () => Study` (exported for tests)
- Consumes: `AliasMap`, `resolveLesson`, `resolveModule` from `@switchyard/kit/aliases`; mirrors `src/progress/store.ts`.

- [ ] **Step 1: Write the failing tests** in `apps/web/src/study/__tests__/store.test.ts` (mirror `progress/__tests__/store.test.ts` style: `bun:test`, `beforeEach(() => study.clear())`, a `buildAliasMap([...])` fixture that renames module `m06` -> `storage` in course `docker`).

```ts
import { beforeEach, expect, test } from "bun:test"
import { buildAliasMap } from "@switchyard/kit/aliases"
import { emptyStudy, loadStudy, study } from "../store"

const map = buildAliasMap([{ id: "docker", modules: [{ id: "storage", aliases: ["m06"], lessons: [{ id: "volumes", aliases: [] }] }] }] as never)
beforeEach(() => study.clear())

test("junk, nothing, and a wrong version load as an empty study", () => {
  expect(loadStudy("{nope", map)).toEqual(emptyStudy())
  expect(loadStudy(null, map)).toEqual(emptyStudy())
  expect(loadStudy(JSON.stringify({ v: 9 }), map)).toEqual(emptyStudy())
})
test("a note under an old module id moves to the new id on load", () => {
  const s = loadStudy(JSON.stringify({ ...emptyStudy(), notes: { global: null, byLesson: { "docker/m06/volumes": { json: {}, text: "hi", updatedAt: 1 } } } }), map)
  expect(Object.keys(s.notes.byLesson)).toEqual(["docker/storage/volumes"])
})
test("an old-id note does not overwrite a note already saved under the new id", () => {
  const s = loadStudy(JSON.stringify({ ...emptyStudy(), notes: { global: null, byLesson: { "docker/m06/volumes": { json: {}, text: "old", updatedAt: 1 }, "docker/storage/volumes": { json: {}, text: "new", updatedAt: 2 } } } }), map)
  expect(s.notes.byLesson["docker/storage/volumes"].text).toBe("new")
  expect(s.notes.byLesson["docker/m06/volumes"]).toBeUndefined()
})
test("setNote stores json, text and a timestamp; deleteNote removes it", () => {
  study.setNote("c/m/l", { type: "doc" }, "hello")
  expect(study.get().notes.byLesson["c/m/l"]).toMatchObject({ text: "hello" })
  expect(study.get().notes.byLesson["c/m/l"].updatedAt).toBeNumber()
  study.deleteNote("c/m/l")
  expect(study.get().notes.byLesson["c/m/l"]).toBeUndefined()
})
test("the global note round-trips", () => {
  study.setGlobalNote({ type: "doc" }, "g")
  expect(study.get().notes.global).toMatchObject({ text: "g" })
})
test("ui position and collapsed persist in the store", () => {
  study.setPos({ x: 10, y: 20 }); study.setCollapsed(true)
  expect(study.get().ui).toMatchObject({ pos: { x: 10, y: 20 }, collapsed: true })
})
test("a write survives a throwing storage", () => {
  const orig = localStorage.setItem
  localStorage.setItem = () => { throw new Error("full") }
  try { expect(() => study.setNote("c/m/l", { type: "doc" }, "x")).not.toThrow() } finally { localStorage.setItem = orig }
  expect(study.get().notes.byLesson["c/m/l"]).toMatchObject({ text: "x" }) // in-memory state still updated
})
```

- [ ] **Step 2: Run the tests, verify they fail** -- Run: `cd apps/web && bun test src/study/__tests__/store.test.ts` -- Expected: FAIL (module `../store` not found).
- [ ] **Step 3: Implement `apps/web/src/study/store.ts`** mirroring `progress/store.ts`: module-level `state`/`aliases`/`listeners`, `readRaw`/`commit` with `try/catch`, the `window` `storage` listener at module scope, `useStudy` with the `useRef` + `shallowEqual` cache. `loadStudy` parses, checks `v === 1` else `emptyStudy()`, then runs `migrateStudy(state, map)`. `migrateStudy` remaps each `notes.byLesson` key: split `"c/m/l"`, if not `known.lesson` and `resolveLesson(map,c,m,l)` returns `{module,lesson}`, move to `"c/<module>/<lesson>"` only when that key is absent. (Bookmarks/highlights are carried unchanged in this slice; their migration arrives with their slices.) `study.clear()` resets to `emptyStudy()` and commits.
- [ ] **Step 4: Run the tests, verify they pass** -- Run: `cd apps/web && bun test src/study/__tests__/store.test.ts` -- Expected: PASS (8 tests).
- [ ] **Step 5: Commit** -- `git add apps/web/src/study/store.ts apps/web/src/study/__tests__/store.test.ts && git commit -m "Add the study store with notes, ui state and rename migration"`

---

## Task 2: Route -> study context

**Files:**
- Create: `apps/web/src/study/context.ts`
- Test: `apps/web/src/study/__tests__/context.test.ts`

**Interfaces:**
- Consumes: `Route` from `@/app/router`.
- Produces: `type StudyContext = { mode: "lesson"; course: string; module: string; lesson: string; lessonKey: string } | { mode: "scope"; course: string; module?: string } | { mode: "overview" }` and `function studyContext(route: Route): StudyContext`.

- [ ] **Step 1: Write the failing tests** in `apps/web/src/study/__tests__/context.test.ts`:

```ts
import { expect, test } from "bun:test"
import { studyContext } from "../context"
test("a lesson route yields lesson mode with the lesson key", () =>
  expect(studyContext({ page: "lesson", course: "c", module: "m", lesson: "l" })).toEqual({ mode: "lesson", course: "c", module: "m", lesson: "l", lessonKey: "c/m/l" }))
test("module and exam routes yield scope mode for the module", () => {
  expect(studyContext({ page: "module", course: "c", module: "m" })).toEqual({ mode: "scope", course: "c", module: "m" })
  expect(studyContext({ page: "exam", course: "c", module: "m" })).toEqual({ mode: "scope", course: "c", module: "m" })
})
test("course and resources routes yield scope mode for the course", () => {
  expect(studyContext({ page: "course", course: "c" })).toEqual({ mode: "scope", course: "c" })
  expect(studyContext({ page: "resources", course: "c" })).toEqual({ mode: "scope", course: "c" })
})
test("catalog, sandbox, progress, review and notfound yield overview", () => {
  for (const page of ["catalog", "sandbox", "progress", "review", "notfound"] as const) expect(studyContext({ page } as never)).toEqual({ mode: "overview" })
})
```

- [ ] **Step 2: Run, verify fail** -- `cd apps/web && bun test src/study/__tests__/context.test.ts` -- Expected: FAIL (module missing).
- [ ] **Step 3: Implement `studyContext`** in `apps/web/src/study/context.ts` with a switch on `route.page`.
- [ ] **Step 4: Run, verify pass.**
- [ ] **Step 5: Commit** -- `git commit -m "Derive the study popup's mode from the current route"`

---

## Task 3: Plaintext excerpt + empty-doc helper

**Files:**
- Create: `apps/web/src/study/notes/excerpt.ts`
- Test: `apps/web/src/study/notes/__tests__/excerpt.test.ts`

**Interfaces:**
- Produces: `function excerptFromDoc(doc: unknown, max?: number): string` (default `max = 160`) and `function isEmptyDoc(doc: unknown): boolean`. Treats the TipTap JSON shape `{ type, content?: Node[], text?: string }`.

- [ ] **Step 1: Write the failing tests** in `apps/web/src/study/notes/__tests__/excerpt.test.ts`:

```ts
import { expect, test } from "bun:test"
import { excerptFromDoc, isEmptyDoc } from "../excerpt"
const doc = { type: "doc", content: [{ type: "paragraph", content: [{ type: "text", text: "Hello " }, { type: "text", text: "world" }] }] }
test("excerpt concatenates text across nested nodes", () => expect(excerptFromDoc(doc)).toBe("Hello world"))
test("an empty doc excerpts to an empty string and is empty", () => {
  const empty = { type: "doc", content: [{ type: "paragraph" }] }
  expect(excerptFromDoc(empty)).toBe(""); expect(isEmptyDoc(empty)).toBe(true); expect(isEmptyDoc(doc)).toBe(false)
})
test("excerpt truncates to the limit with an ellipsis", () => expect(excerptFromDoc({ type: "doc", content: [{ type: "paragraph", content: [{ type: "text", text: "x".repeat(300) }] }] }, 10)).toBe("xxxxxxxxx…"))
```

- [ ] **Step 2: Run, verify fail.**
- [ ] **Step 3: Implement** a recursive text-node walk; collapse runs of whitespace; truncate to `max` with a trailing `…` when longer.
- [ ] **Step 4: Run, verify pass.**
- [ ] **Step 5: Commit** -- `git commit -m "Add a plaintext excerpt helper for note previews"`

---

## Task 4: Port the text-only TipTap extension set

**Files:**
- Create: `apps/web/src/study/editor/extensions/` (copied + adapted from `discord/apps/client/src/modules/rich-text/editor/extensions/`), and `apps/web/src/study/editor/extensions.ts`.
- Modify: `apps/web/package.json` (add `@tiptap/core`, `@tiptap/pm`, `@tiptap/react` ^3.28, `lowlight` ^3.3 -- match the Discord repo's versions).

**Interfaces:**
- Produces: `const studyExtensions: Extensions` (the assembled text-only list) from `apps/web/src/study/editor/extensions.ts`.

**TDD exception (partner-approved):** TipTap cannot be instantiated in the `bun:test` env (no DOM), and this task is a mechanical port of existing, working extensions. It is verified by typecheck + build, and behavior is smoke-checked manually in Task 7. No unit test.

- [ ] **Step 1: Copy and adapt the portable files.** Port: `bold-mark`, `italic-mark`, `strike-mark`, `underline-mark`, `code-mark`, `spoiler-mark`, `text-node`, `hard-break-node`; the live-markdown system (`markdown-live-parse`, `markdown-live-toggle`, `markdown-delimiter`, `markdown-delimiter-mark`, `markdown-delimiter-integrity`, `markdown-live-input-rule`); the code-fence suite (`code-fence-mark`, `code-fence-integrity`, `code-fence-live-preview`, `code-fence-provisional`, `code-fence-highlight`, `code-fence-spacing`); `double-click-select-content`. Rewrite any `@/`-style Discord imports to this repo's paths; drop any import that reaches Discord state. **Do not** copy: everything under `mentions/`, `emoji-*`, `*-sticker*`, `node-insert-registry`, `mention-extensions`, `chat-enter-keymap`, `chat-arrow-up-keymap`, `chat-escape-keymap`, `max-length-limit`, `audio-message/`.
- [ ] **Step 2: Assemble `extensions.ts`** exporting `studyExtensions` = Document + the ported text/paragraph/hard-break nodes + marks + bullet/ordered list + heading + blockquote + link + the markdown-live and code-fence extensions. (StarterKit may supply the stock nodes; the ported extensions supply the marks and the live-markdown/code-fence behavior.)
- [ ] **Step 3: Typecheck + build** -- Run: `cd apps/web && bun install && bun run typecheck && bun run build` -- Expected: both succeed; no reference to any dropped Discord module remains (`grep -rL` clean).
- [ ] **Step 4: Commit** -- `git commit -m "Port the text-only TipTap editor extensions"`

---

## Task 5: Toolbar + NoteEditor component

**Files:**
- Create: `apps/web/src/study/editor/toolbar.tsx`, `apps/web/src/study/editor/note-editor.tsx`
- Test: `apps/web/src/study/editor/__tests__/toolbar.test.tsx`

**Interfaces:**
- Consumes: `studyExtensions` (Task 4), `excerptFromDoc`/`isEmptyDoc` (Task 3).
- Produces: `function StudyToolbar({ editor }: { editor: Editor | null }): JSX.Element` and `function NoteEditor({ value, onChange }: { value: unknown; onChange: (json: unknown, text: string) => void }): JSX.Element` (default export of `note-editor.tsx` for lazy import). `onChange` fires debounced with the editor's JSON and `excerptFromDoc(json)`.

- [ ] **Step 1: Write the failing test** in `toolbar.test.tsx`:

```tsx
import { expect, test } from "bun:test"
import { renderToStaticMarkup } from "react-dom/server"
import { StudyToolbar } from "../toolbar"
test("the toolbar renders an accessible control for each text format", () => {
  const html = renderToStaticMarkup(<StudyToolbar editor={null} />)
  for (const label of ["Bold", "Italic", "Strikethrough", "Underline", "Inline code", "Bullet list", "Numbered list", "Heading", "Quote", "Link", "Code block"]) expect(html).toContain(label)
})
```

- [ ] **Step 2: Run, verify fail.**
- [ ] **Step 3: Implement `StudyToolbar`** using `apps/web/src/ui/` button primitives + `lucide-react` icons, each control carrying an `aria-label` from the list; controls are disabled when `editor` is `null`. Implement `NoteEditor` with TipTap's `useEditor({ extensions: studyExtensions, content: value })`, rendering `<StudyToolbar editor={editor}/>` + `<EditorContent/>`, calling `onChange` debounced on update. (The editor is exercised manually in Task 7; this step's gate is the toolbar test + typecheck/build.)
- [ ] **Step 4: Run the toolbar test + typecheck** -- Run: `cd apps/web && bun test src/study/editor/__tests__/toolbar.test.tsx && bun run typecheck` -- Expected: PASS.
- [ ] **Step 5: Commit** -- `git commit -m "Add the note editor and its formatting toolbar"`

---

## Task 6: StudyPopupView (presentational)

**Files:**
- Create: `apps/web/src/study/popup/study-popup-view.tsx`
- Test: `apps/web/src/study/popup/__tests__/study-popup-view.test.tsx`

**Interfaces:**
- Consumes: `StudyContext` (Task 2), `Note` (Task 1).
- Produces: `function StudyPopupView(props: { context: StudyContext; collapsed: boolean; onToggle: () => void; children?: ReactNode }): JSX.Element`. The view is pure (no hooks reading module state): collapsed renders a pill; expanded renders a header (drag handle + title from `context`) and a body slot (`children`); the card carries `role`/`aria-label` and a viewport-clamp (the drag container class). The editor is passed in as `children` by the container so the view stays SSR-safe.

- [ ] **Step 1: Write the failing tests** in `study-popup-view.test.tsx`:

```tsx
import { expect, test } from "bun:test"
import { renderToStaticMarkup } from "react-dom/server"
import { StudyPopupView } from "../study-popup-view"
const lesson = { mode: "lesson", course: "c", module: "m", lesson: "l", lessonKey: "c/m/l" } as const
test("collapsed, it renders a pill and no body", () => {
  const html = renderToStaticMarkup(<StudyPopupView context={lesson} collapsed onToggle={() => {}}>BODY</StudyPopupView>)
  expect(html).toContain("Study notes"); expect(html).not.toContain("BODY")
})
test("expanded, it renders the header, a drag handle and the body", () => {
  const html = renderToStaticMarkup(<StudyPopupView context={lesson} collapsed={false} onToggle={() => {}}>BODY</StudyPopupView>)
  expect(html).toContain("BODY"); expect(html).toContain("data-drag-handle"); expect(html).toContain('aria-label="Study notes"')
})
test("the card constrains itself to the viewport", () => {
  const html = renderToStaticMarkup(<StudyPopupView context={lesson} collapsed={false} onToggle={() => {}}>x</StudyPopupView>)
  expect(html).toContain("max-w-"); expect(html).toContain("fixed")
})
```

- [ ] **Step 2: Run, verify fail.**
- [ ] **Step 3: Implement `StudyPopupView`** with the site's `ui/` primitives + Tailwind v4 tokens (`bg-background`, `border`, `shadow`, `rounded`), a `data-drag-handle` header, `role="dialog"`/`aria-label="Study notes"`, and `fixed` + `max-w-*` + inset classes so it cannot leave the viewport.
- [ ] **Step 4: Run, verify pass.**
- [ ] **Step 5: Commit** -- `git commit -m "Add the presentational study popup view"`

---

## Task 7: StudyPopup container, mount, and notes end-to-end

**Files:**
- Create: `apps/web/src/study/popup/study-popup.tsx`, `apps/web/src/study/index.ts`
- Modify: `apps/web/src/app/app.tsx` (mount `<StudyPopup/>` once at the root), `apps/web/src/main.tsx` (call `initStudy(aliasMap)` beside `initProgress`).

**Interfaces:**
- Consumes: `study`/`useStudy` (Task 1), `studyContext` (Task 2), `NoteEditor` (Task 5, lazy), `StudyPopupView` (Task 6), `useRoute` (`@/app/use-route`), `aliasMap` (`@/content`).
- Produces: `StudyPopup` (default export of `study/index.ts`) and the mount.

- [ ] **Step 1: Write the failing test** in `apps/web/src/study/popup/__tests__/study-popup.test.tsx`: SSR `<StudyPopup/>` after `study.clear()` and assert it renders the collapsed pill by default (container reads `useStudy`/`useRoute`; in SSR the route defaults to catalog -> overview, collapsed default). Assert no editor markup is present when collapsed.

```tsx
import { expect, test } from "bun:test"
import { renderToStaticMarkup } from "react-dom/server"
import StudyPopup from "../study-popup"
import { study } from "../../store"
test("the popup mounts collapsed with no editor in the first paint", () => {
  study.clear()
  const html = renderToStaticMarkup(<StudyPopup />)
  expect(html).toContain("Study notes")
  expect(html).not.toContain("ProseMirror")
})
```

- [ ] **Step 2: Run, verify fail.**
- [ ] **Step 3: Implement `StudyPopup`**: read `useRoute()` -> `studyContext`, read `useStudy` for `ui` + the relevant `Note`, render `<StudyPopupView context collapsed onToggle>`; when expanded, render the body for the mode -- lesson/scope shows a `Suspense`-wrapped `lazy(() => import("../editor/note-editor"))` bound to `study.setNote`/`study.setGlobalNote` (empty doc via `isEmptyDoc` -> `study.deleteNote`); overview shows the global note + an empty-state placeholder (module cards arrive in the overview slice). Drag via `motion` with `dragConstraints` to the viewport, persisting `study.setPos`. Mount `<StudyPopup/>` in `app.tsx`; add `initStudy(aliasMap)` in `main.tsx`.
- [ ] **Step 4: Verify** -- Run: `cd apps/web && bun test src/study && bun run typecheck && bun run build` -- Expected: all study tests pass, typecheck and build clean. Then **manual smoke via the `run` skill**: open a lesson page, confirm the popup drags and stays on-screen, type a note with bold/italic/a code block, reload, confirm it persists; open a general page, confirm the global note + empty state.
- [ ] **Step 5: Commit** -- `git commit -m "Mount the draggable study popup and wire notes end to end"`

---

## Later slices (each its own plan, after Slice 1 lands)

- **Slice 2 -- Bookmarks.** Consumes the store (`bookmarks: Bookmark[]`), the popup, and heading ids (`headingId` in `blocks/markdown.tsx`). "Bookmark this spot" captures route + nearest heading id + editable label; a list in the popup navigates + scrolls. Extend `migrateStudy` to remap each bookmark's `{course, module, lesson}`.
- **Slice 3 -- Overview on general pages.** Consumes the store + `@/content` `courses`. Replaces the Slice 1 overview placeholder with course/module-grouped cards (counts, course icon, generic module icon), drill-in to a clean list, plaintext-excerpt previews via `excerptFromDoc`.
- **Slice 4 -- Highlights.** Consumes the store (`highlights`), a text-quote anchor module (`createAnchor`/`findAnchor`, pure, fully TDD'd), a selection toolbar over `.prose-lesson`, and a no-op-when-empty rehype plugin added to `blocks/markdown.tsx` that wraps matches in `<mark>`; orphans listed in the popup. Extend `migrateStudy` to remap highlight keys.
