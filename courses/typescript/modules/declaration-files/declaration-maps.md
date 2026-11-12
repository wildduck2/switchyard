---
id: declaration-maps
title: "Declaration maps"
summary: "A declaration map — a `.d.ts.map` file emitted with `--declarationMap` — links each line of a generated `.d.ts` back to the `.ts` source it came from, so an editor's Go to Definition jumps a consumer into your real source instead of stopping at the type stub. This lesson emits a declaration map beside a build, reads the `sourceMappingURL` comment that ties the `.d.ts` to it and the `sources` field that ties the map back to the `.ts`, and places declaration maps next to the source maps you already know."
minutes: 24
objectives:
  - "Emit a `.d.ts.map` with `--declarationMap`"
  - "Explain that a declaration map links a `.d.ts` back to its `.ts` source"
  - "Find the `sourceMappingURL` comment and the map's `sources` field"
  - "Contrast a declaration map with a runtime source map"
  - "Know when shipping declaration maps helps a consumer"
sources:
  - title: "TSConfig: declarationMap"
    url: https://www.typescriptlang.org/tsconfig/#declarationMap
  - title: "TSConfig: sourceMap"
    url: https://www.typescriptlang.org/tsconfig/#sourceMap
  - title: "TypeScript Handbook: Project References"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html
resources:
  - title: "TypeScript Handbook: Publishing declaration files"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/publishing.html
    kind: docs
    note: "Shipping a package well means shipping the `.ts` sources a declaration map points at — otherwise Go to Definition has nothing to open. The publishing side of what this lesson emits."
  - title: "Source Map Revision 3 proposal"
    url: https://sourcemaps.info/spec.html
    kind: reference
    note: "The format a `.d.ts.map` follows — the `version`, `sources`, `names` and `mappings` fields are the same source-map spec used for runtime maps. Background for reading the JSON this lesson prints."
---

## The problem a declaration map solves

When a consumer installs your typed package and runs Go to Definition on `area`, their editor opens the `.d.ts` — the generated stub, with signatures and no bodies. That is often not what they wanted; they wanted your actual source, the `geometry.ts` with the real implementation. A **declaration map** fixes exactly this. With `--declarationMap`, the compiler emits a `.d.ts.map` alongside each `.d.ts`, and that map lets the editor follow a type in the `.d.ts` all the way back to the line in the `.ts` it was generated from.

Build the library with the flag added:

```console runnable
$ mkdir -p ~/lab/declaration-files/maps

$ cd ~/lab/declaration-files/maps

$ cat > geometry.ts <<'EOF'
export interface Rect {
  width: number
  height: number
}

export function area(r: Rect): number {
  return r.width * r.height
}

export function perimeter(r: Rect): number {
  return 2 * (r.width + r.height)
}
EOF

$ tsc --declaration --declarationMap geometry.ts

$ ls
geometry.d.ts
geometry.d.ts.map
geometry.js
geometry.ts
```

A third output appeared: `geometry.d.ts.map`, next to the `.d.ts` and `.js`. That is the declaration map. It is never shipped to run — it exists only so a tool can trace a declaration back to its source.

## The two links

A declaration map works by two references that point at each other. The first lives at the bottom of the `.d.ts`: a comment naming its map.

```console runnable
$ grep sourceMappingURL geometry.d.ts
//# sourceMappingURL=geometry.d.ts.map
```

That `//# sourceMappingURL=geometry.d.ts.map` is how an editor, looking at the `.d.ts`, knows which map to load. The second reference lives inside the map, pointing the other way — back at the original source:

```console
$ cat geometry.d.ts.map
{"version":3,"file":"geometry.d.ts","sourceRoot":"","sources":["geometry.ts"],"names":[],"mappings":"AAAA,MAAM,WAAW,IAAI;IACnB,KAAK,EAAE,MAAM,CAAA;..."}
```

Read the fields. `"file":"geometry.d.ts"` names the declaration this map describes. `"sources":["geometry.ts"]` names the original TypeScript — this is the link that lets Go to Definition land in `geometry.ts`. `"mappings"` is the dense, encoded position data: for each spot in the `.d.ts`, the exact line and column in the source it corresponds to. You never read `mappings` by hand; the editor decodes it. The two files together form a chain: the `.d.ts` points at the `.d.ts.map`, and the `.d.ts.map` points at the `.ts`.

```quiz
id: declmap-sources
question: "In a `.d.ts.map`, what does the `sources` field point at, and why does it matter?"
options:
  - text: "The original `.ts` file the declaration was generated from — it is what lets Go to Definition jump into the real source"
    correct: true
  - "The compiled `.js` file, for runtime debugging"
  - "The `node_modules` folder the package installs into"
  - "A list of every file that imports the declaration"
explain: "`sources` names the TypeScript the `.d.ts` came from. An editor reads it to turn a position in the stub into a position in your actual source, so navigating a type lands on the implementation rather than the generated declaration."
```

## Alongside the source map you already know

You met **source maps** earlier in the course: `--sourceMap` emits a `.js.map` that links the running JavaScript back to the TypeScript, so a debugger shows you `.ts` line numbers and the Chrome or Node debugger steps through your real code. A declaration map is the same idea moved up one level — from runtime to types:

```text
--sourceMap       .js  →  .js.map   →  .ts     (a debugger steps through source)
--declarationMap  .d.ts → .d.ts.map →  .ts     (an editor navigates to source)
```

A source map serves a *debugger* following running code; a declaration map serves an *editor* following a type. A library that ships both — the `.js`, the `.d.ts`, the `.js.map`, the `.d.ts.map`, and the `.ts` sources — lets a consumer both step into your code at runtime and jump into it from a type. Declaration maps earn their keep most in a monorepo with project references, where one package constantly navigates into another's types and you want those jumps to land on source.

```quiz
id: declmap-vs-sourcemap
question: "How does a declaration map (`--declarationMap`) differ from a source map (`--sourceMap`)?"
options:
  - text: "A declaration map links a `.d.ts` back to source for editor navigation; a source map links a `.js` back to source for runtime debugging"
    correct: true
  - "They are the same file with two names"
  - "A declaration map is for runtime; a source map is for types"
  - "A declaration map replaces the need to emit a `.d.ts`"
explain: "Both map generated output back to the `.ts`, but at different levels: `--sourceMap` serves a debugger stepping through the compiled `.js`, and `--declarationMap` serves an editor navigating from a `.d.ts` type into the source it came from."
```

```mistakes
- **Shipping a declaration map but not the `.ts` sources.** The map points at `geometry.ts`; if that file is not in the package, Go to Definition has nothing to open. Ship the sources the map references, or the map is dead weight.
- **Expecting a declaration map to affect runtime.** It is editor-time only. It changes navigation, never what the code does or how fast it loads.
- **Confusing it with a source map.** `--sourceMap` is for debugging the running JavaScript; `--declarationMap` is for navigating types. A library often wants both.
- **Turning it on for an app you do not publish.** Declaration maps help *consumers* of a package navigate into it. For a leaf application that ships no types, they are just extra files.
```

## Practice

```task
id: declmap-emit
title: Emit a declaration map and find its links
goal: |
  Work in `~/lab/declaration-files/map-task`. A `counter.ts` library is already there. Compile it with both declarations and declaration maps so that `counter.d.ts`, `counter.d.ts.map`, and `counter.js` are all produced.

  A check that the map was emitted should print:

  ```
  ok
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-files/map-task
  cat > /home/learner/lab/declaration-files/map-task/counter.ts <<'EOF'
  export function makeCounter(start: number): () => number {
    let n = start
    return () => n++
  }
  EOF
hints:
  - 'Turn on both flags: `--declaration --declarationMap`.'
  - 'The command is `tsc --declaration --declarationMap counter.ts`.'
  - 'Afterwards a `counter.d.ts.map` sits beside `counter.d.ts`.'
checks:
  - name: The declaration map is emitted
    run: cd /home/learner/lab/declaration-files/map-task && tsc --declaration --declarationMap counter.ts && test -f counter.d.ts.map && echo ok
    expect: ok
  - name: The declaration references its map
    run: cd /home/learner/lab/declaration-files/map-task && grep -q 'sourceMappingURL=counter.d.ts.map' counter.d.ts && echo found
    expect: found
solution: |
  cd ~/lab/declaration-files/map-task
  tsc --declaration --declarationMap counter.ts
  ls
  grep sourceMappingURL counter.d.ts
```

```task
id: declmap-sources-link
title: Confirm the map links back to the source
goal: |
  Still in `~/lab/declaration-files/source-task`, a `mathx.ts` library is present. Emit its declaration map, then confirm the generated `mathx.d.ts.map` names `mathx.ts` in its `sources` field — the link that makes Go to Definition land on the original source.

  A check for the source link should print:

  ```
  linked
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-files/source-task
  cat > /home/learner/lab/declaration-files/source-task/mathx.ts <<'EOF'
  export function clamp(n: number, lo: number, hi: number): number {
    return Math.max(lo, Math.min(hi, n))
  }
  EOF
hints:
  - 'Emit the map with `tsc --declaration --declarationMap mathx.ts`.'
  - 'The map is JSON; its `sources` array holds `"mathx.ts"`.'
  - 'Grep the map for `"sources":["mathx.ts"]`.'
checks:
  - name: The map lists the original source
    run: cd /home/learner/lab/declaration-files/source-task && tsc --declaration --declarationMap mathx.ts && grep -q '"sources":\["mathx.ts"\]' mathx.d.ts.map && echo linked
    expect: linked
  - name: The declaration map file exists
    run: cd /home/learner/lab/declaration-files/source-task && test -f mathx.d.ts.map && echo ok
    expect: ok
solution: |
  cd ~/lab/declaration-files/source-task
  tsc --declaration --declarationMap mathx.ts
  cat mathx.d.ts.map
```
