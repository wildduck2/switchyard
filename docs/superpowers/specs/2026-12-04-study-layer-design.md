# Study Layer for the Switchyard site -- design

**Status:** reviewed against the codebase and ready to build. Owner said go (2026-12-04).
**Date:** 2026-12-04
**Target app:** `apps/web` (`@switchyard/web`) -- Vite 8 + React 19.3 client SPA, Tailwind v4, `@gentleduck/*` design system, hash router, no backend.

## Intent and why

The learner reads programming courses on the site and wants a personal place to think alongside the content: jot notes, highlight passages, and drop bookmarks they can jump back to. Today there is nowhere to do this -- the site is read-only content. The goal is a personal "study layer" that sits over the courses: everything the learner adds is theirs, saved in their own browser, and organized the way the courses are (course > module > lesson).

This is for one person (the site owner), not a shipped multi-user feature. That removes accounts, servers, and sync from scope and lets everything live in `localStorage`.

## What it is (three parts, one home)

Notes, highlights, and bookmarks are one system seen from three angles. They share storage, they share the course > module > lesson keying, and they are all surfaced through a single draggable popup.

1. **Notes** -- a rich-text note per lesson, plus one global note. Notes roll up by module and course for browsing.
2. **Highlights** -- select prose text in a lesson and paint it; it stays painted on return.
3. **Bookmarks** -- a named pointer to a spot in a course; click it to navigate there and scroll to it.

### The popup

- A floating card, bottom-right by default, dragged anywhere by its header, kept within the viewport.
- Collapses to a small pill when not in use; remembers position and collapsed state across visits.
- Clean: quiet border, soft shadow, rounded, matches the site theme (light/dark). Mounted once so it is available on every route.
- **Context-aware** by the current route:
  - On a **lesson** page (`#/learn/<course>/<module>/<lesson>`) -> that lesson's note, front and center in the editor, with a course > module breadcrumb and quick links to sibling notes in the same module.
  - On a **module or course** page (`#/learn/<course>/<module>`, `#/learn/<course>`) -> that scope's notes as a tidy list of lessons.
  - On a **general** page -> an **overview**: cards grouped by course then module, each with an icon and counts (notes / highlights / bookmarks); click a card to drill into that module and read or edit its items cleanly. "General" is precisely the routes with no course: catalog (`#/`), sandbox, progress, review.

## Goals

- A personal notes system keyed to course > module > lesson, with a per-lesson note and a single global note.
- A draggable, collapsible, position-remembering popup that is context-aware by route.
- A text-only rich editor ported from the Discord app's TipTap editor (see Approaches): bold, italic, strike, underline, inline code, bullet/ordered lists, headings, blockquote, links, and fenced code blocks with syntax highlighting. Live markdown shortcuts as you type.
- Highlights over lesson prose, resilient to content edits, with graceful handling when the underlying text is gone.
- Named bookmarks that navigate and scroll to a spot.
- An overview on general pages: course/module-grouped cards with icons, drill-in to a clean list.
- Everything saved in the browser (localStorage), synced across tabs, surviving reloads.

## Non-goals (deliberately out)

- No accounts, no server, no cross-device sync. One browser profile holds the data.
- No emoji, no stickers, no images, no media or file attachments of any kind. Text only.
- No @mentions, #channels, presence, or any chat behavior from the source editor.
- No collaborative/real-time editing.
- No highlighting inside code blocks (CodeMirror) in v1 -- prose only. (Possible later as line-level.)
- No export/import in v1. (Storing the editor's JSON keeps export possible later -- TipTap can serialize that JSON to markdown when export is actually built; see Approaches.)

## Anti-goals (failure even if it "works")

- A highlight that silently lands on the wrong text after a lesson edit. Wrong is worse than absent; an unanchorable highlight must be shown as "orphaned," never repainted elsewhere.
- A popup that covers content you can't move, or that can be dragged fully off-screen and lost.
- A heavy editor bundle that slows the site's first load. The editor must load lazily (only when the popup opens).
- Notes that can be lost by a storage hiccup, a schema change, or a content rename without the learner noticing (writes degrade gracefully like `stored.ts`; renames are migrated, below).

## Constraints (from the codebase; copy verbatim into tasks)

- `apps/web`: Vite SPA, React **19.3**, TypeScript ~5.9, path alias `@/* -> src/*`, rendered in `<StrictMode>`. No SSR, no server components (`window`/`localStorage` always available).
- Styling: Tailwind CSS **v4**, theme via CSS variables (zinc/oklch), dark mode via `.dark` class. Local UI primitives in `apps/web/src/ui/`. Icons: `lucide-react`. Class helper `cn` in `apps/web/src/lib/utils.ts`.
- Persistence: localStorage only, through `apps/web/src/lib/stored.ts` (`browserStore`, `readJson`/`writeJson`, blocked-storage fallback). Pattern to mirror: `apps/web/src/blocks/drafts.ts` (per-lesson keyed record).
- Global state: hand-rolled `useSyncExternalStore` store, pattern at `apps/web/src/progress/store.ts` (persists + cross-tab `storage`-event sync). No Redux/Zustand; do not add one.
- Routing: hash router, `apps/web/src/app/router.ts` + `apps/web/src/app/use-route.ts`. Routes exist for catalog, course, module, lesson, exam, resources, sandbox, progress, review. `routeCourse(route)` returns the course or `null`; `null` means a general page.
- Content: `@/content` exports `courses` (the full titled, ordered course > module > lesson tree -- use for breadcrumbs and overview grouping), `aliasMap`, and `known` (`known.lesson`/`known.module` test whether an id exists today).
- Lesson rendering: `apps/web/src/blocks/markdown.tsx` renders lesson prose with `react-markdown` + `remark-gfm` and **no rehype plugins**; raw HTML in the source is not rendered. Headings (h2-h4) get `id`s via `headingId`; paragraphs and list items do not. A lesson body is a list of blocks (markdown, callouts, diagrams, figures, code, interactive), each markdown/callout rendered through this pipeline inside a `.prose-lesson` wrapper. Code blocks render through CodeMirror, not markdown.
- Drag: `motion` (Framer successor, v13) already a dependency -> use `motion` drag; alternatively `@gentleduck/motion` or the hand-rolled pointer-drag in `apps/web/src/lib/overlay-scrollbar.ts`.
- Mount point: `apps/web/src/app/app.tsx` (single root; mounting once here puts the widget on every route).

## Approaches considered

**Rich editor.** (chosen) *Port the Discord TipTap editor, text-only.* TipTap v3 (ProseMirror) with the self-contained extensions copied from `discord/apps/client/src/modules/rich-text/editor/extensions/` -- the marks, the live-markdown-delimiter system, and the code-fence/lowlight suite -- dropping everything coupled to the Discord backend (emoji manifest, mentions, presence, stickers, chat keymaps) and all media. Chosen because it matches the request, both repos already share React 19 + Tailwind v4 + the `@gentleduck/*` ecosystem (so the port is friendly), and code-block syntax highlighting is genuinely useful for notes on programming courses.
  - *Alt: fresh minimal TipTap* (StarterKit + a few official extensions). Same engine, less custom code, but loses the live-markdown polish. Kept as the fallback if the port's adapt cost runs high.
  - *Alt: markdown + textarea.* Lightest, no new engine, but not WYSIWYG and not what was asked. Rejected.

**Note storage format.** (chosen) *TipTap JSON (the editor's own document), plus a short derived plaintext excerpt for card previews.* Lossless by construction -- the exact failure the markdown route hits (underline round-trips to bold, spoiler has no markdown form) cannot happen, because what is stored is what the editor holds. Card previews need only a plaintext snippet (no renderer); opening a note shows it in the editor itself, so no second render path exists to drift. Export stays possible later: TipTap serializes JSON to markdown when export is built and tested.
  - *Alt: markdown via `tiptap-markdown`.* Human-readable and reuses `react-markdown`, but underline and spoiler don't round-trip through remark-gfm (they'd need raw-HTML marks plus `rehype-raw` + `rehype-sanitize` in a second renderer), and previews don't actually need a markdown renderer. The portability it buys is export, which v1 doesn't ship. Rejected for v1.

**Highlight anchoring.** (chosen) *Text-quote anchoring* (the hypothes.is / W3C model): store the highlighted text plus a short prefix/suffix of surrounding context, and re-find it in the rendered lesson. Survives small edits; when the quote can't be found, the highlight is marked orphaned and listed, never repainted. Because the lesson prose is React-owned and paragraphs carry no ids, the re-find runs as a small **rehype plugin added to the `markdown.tsx` pipeline** that wraps matching text in a `<mark>` at render time -- not post-render DOM surgery, which would fight React/StrictMode. The plugin is a no-op when a block has no anchors. A quote is matched within a block's text and disambiguated by prefix/suffix, so no change to the lesson's block structure is needed. *Alt: DOM/character offsets* -- break on any re-render or edit. Rejected.

**Client state.** (chosen) *One `useSyncExternalStore` store + `stored.ts`*, mirroring `progress/store.ts`, under a single key `switchyard.study.v1`, with cross-tab sync. Matches the codebase; no new state library.

## Decided shape

**Storage (one key `switchyard.study.v1`):**
```
{
  notes:     { global: Note, byLesson: { "<course>/<module>/<lesson>": Note } },   // Note = { json: TipTapDoc, text: string, updatedAt }
  bookmarks: [ { id, course, module, lesson, anchorId, label, createdAt } ],
  highlights:{ "<course>/<module>/<lesson>": [ { id, quote, prefix, suffix, color, createdAt } ] },
  ui:        { pos: {x,y}, collapsed, lastTab }
}
```
- `Note.json` is the editor document (source of truth); `Note.text` is a short derived plaintext excerpt for card previews.
- One store module (`apps/web/src/study/store.ts`) exposing mutators + `useStudy(selector)`, persisting through `stored.ts`, cross-tab synced like `progress/store.ts`.
- Writes debounced; every write wrapped so a storage failure is swallowed the way `stored.ts` already does, and the UI shows a quiet "saved"/"couldn't save" state.
- **Rename migration (in the store, no kit change):** on load, for each `byLesson` key, each `highlights` key, and each bookmark triple, if the id is not `known` and `resolveLesson`/`resolveModule` (already exported from `@switchyard/kit/aliases`) maps it to a current id, move the entry to the new key when the target is empty, and re-save -- the same "move only if empty" rule `migrateProgress` uses. `aliasMap` and `known` come from `@/content`.

**Editor (`apps/web/src/study/editor/`):** ported TipTap core + pruned extensions, lazy-loaded when the popup first opens. Toolbar built from the site's own `apps/web/src/ui/` primitives + `lucide-react` icons (not the Discord chrome). Stores TipTap JSON; recomputes the plaintext excerpt on save. No `tiptap-markdown`, `rehype-raw`, or `rehype-sanitize` in v1.

**Popup (`apps/web/src/study/`):** one component mounted in `app.tsx`; `motion` drag constrained to the viewport; collapse-to-pill; reads the current route via `use-route` to choose lesson / scope / overview mode.

**Highlights:** a selection toolbar over lesson content offering "highlight"; stored as text-quote anchors; re-found and wrapped by the `markdown.tsx` rehype plugin; orphans surface in the popup's highlight list for that lesson.

**Bookmarks:** "bookmark this spot" captures route + nearest heading id (headings carry ids) + an editable label (defaulted from the heading text); listed in the popup and the overview; clicking navigates + scrolls.

## Management and edge cases

- Every note, highlight, and bookmark is deletable; a note emptied in the editor is dropped from storage. A "clear this module" / "clear all" action lives in the overview.
- Clean empty states in each popup mode (no note yet, no bookmarks, no highlights).
- A keyboard shortcut toggles the popup (the site already has a global shortcuts system and dialog); Escape collapses it.
- The popup is a labeled region that does not trap page focus; the drag handle is reachable and the card cannot be stranded off-screen.
- Storage quota / blocked storage: the existing `stored.ts` fallback already swallows failures; the popup reflects a "couldn't save" state rather than throwing.

## Build slices (each ships on its own)

1. **Study store + draggable popup + notes.** The store, persistence, rename migration, and cross-tab sync; the draggable/collapsible popup shell; context detection by route; and the ported text-only TipTap editor wired to per-lesson + global notes. This is the backbone and most of the plumbing.
2. **Bookmarks.** Capture/list/jump. Reuses the store and the popup.
3. **Overview on general pages.** Course/module-grouped cards with icons and counts, drill-in to a clean list, plaintext-excerpt previews (no markdown renderer needed). Needs notes + bookmarks to exist to show them.
4. **Highlights.** Selection toolbar, text-quote anchoring, the `markdown.tsx` rehype plugin, orphan handling. Most technically involved, so last.

## Left to the builder

- Final pruned TipTap extension list and whether to keep the `spoiler` mark (a nice "hide the answer" affordance for study notes, text-only and lossless in JSON) -- builder's call, default: keep it. Optionally keep `tiptap-markdown` for paste-as-markdown only (not for storage).
- Exact visual layout of the popup states, cards, and lists within the "clean, matches the site" direction; the per-module icon (Module has no icon field; Course does, so the course icon marks the group).
- Debounce timings, excerpt length, pill size, default popup dimensions, the toggle shortcut key.
- Whether sibling-note quick links in the lesson view are a dropdown or a small row.

## Verified against the code (reviewer pass, 2026-12-04)

A fresh reviewer read the draft against both repos, and the load-bearing claims were checked in the actual files:

- Routes and the general-page definition: confirmed in `router.ts` (course and module pages exist; `routeCourse` returns null for catalog/sandbox/progress/review).
- Rename migration needs no `@switchyard/kit` change: `resolveLesson` and `resolveModule` are already exported from `kit/aliases`, and `aliasMap`/`known` from `@/content`, so the whole migration lives in the study store. (The earlier draft overstated this as a kit change.)
- Storage format reversed from markdown to TipTap JSON (my call): markdown's only real benefit here was export, which v1 doesn't ship, while it broke underline/spoiler round-tripping; JSON is lossless and previews use a plaintext excerpt, so `rehype-raw`/`rehype-sanitize`/`tiptap-markdown` drop out of v1.
- Highlights: `markdown.tsx` is `react-markdown` + `remark-gfm`, no rehype, headings carry ids and paragraphs don't -- so highlights are a no-op rehype plugin in that pipeline, matched per block and disambiguated by prefix/suffix, with no change to block structure.
- Deps: `motion`, `react-markdown`, `remark-gfm`, `lucide-react`, `@gentleduck/*` all present; no `@tiptap/*` yet (the port adds them); code blocks already use CodeMirror.
