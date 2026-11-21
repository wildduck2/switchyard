---
id: declaration-maps
title: "Declaration maps"
summary: "A declaration map is a `.d.ts.map` file, emitted with `--declarationMap`, that links each position in a generated `.d.ts` back to the `.ts` source that it came from. With it, Go to Definition in the editor of a user jumps into your real source instead of stopping at the declaration. This lesson emits a declaration map beside a build and reads the `sourceMappingURL` comment that ties the `.d.ts` to it and the `sources` field that ties the map back to the `.ts`. It then emits a runtime source map next to it and compares the two."
minutes: 24
objectives:
  - "Emit a `.d.ts.map` with `--declarationMap`"
  - "Explain that a declaration map links a `.d.ts` back to its `.ts` source"
  - "Find the `sourceMappingURL` comment and the `sources` field of the map"
  - "Compare a declaration map with a runtime source map"
  - "Know when shipping declaration maps helps the users of a package"
sources:
  - title: "TSConfig Reference: declarationMap"
    url: https://www.typescriptlang.org/tsconfig/#declarationMap
  - title: "TSConfig Reference: sourceMap"
    url: https://www.typescriptlang.org/tsconfig/#sourceMap
  - title: "TypeScript Handbook: Project References"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html
resources:
  - title: "TypeScript Handbook: Publishing"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/publishing.html
    kind: docs
    note: "The publishing side of what this lesson emits. A package that ships declaration maps also has to ship the `.ts` sources that they point at, or Go to Definition has nothing to open."
  - title: "ECMA-426: Source Map Format Specification"
    url: https://tc39.es/ecma426/
    kind: reference
    note: "The standard format that a `.d.ts.map` follows. The `version`, `sources`, `names` and `mappings` fields are the same as in a runtime source map, so it explains the JSON that this lesson prints."
---

## The problem a declaration map solves

When someone installs your typed package and runs Go to Definition on `area`, their editor opens the `.d.ts`, the generated file with signatures and no bodies. Often they wanted your source instead, the `geometry.ts` with the real implementation. A *declaration map* fixes this. With `--declarationMap`, the compiler emits a `.d.ts.map` beside each `.d.ts`, and that map lets the editor follow a type in the `.d.ts` back to the line in the `.ts` that produced it.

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

A third output appeared, `geometry.d.ts.map`, next to the `.d.ts` and the `.js`. That is the declaration map. Nothing runs it. It exists only so that a tool can trace a declaration back to its source.

## The two links

A declaration map works through two references, one in each direction. The first is a comment at the bottom of the `.d.ts` that names its map:

```console runnable
$ grep sourceMappingURL geometry.d.ts
//# sourceMappingURL=geometry.d.ts.map
```

An editor that opens the `.d.ts` reads `//# sourceMappingURL=geometry.d.ts.map` to know which map to load. The second reference is inside the map and points the other way, back at the original source:

```console runnable
$ cat geometry.d.ts.map
{"version":3,"file":"geometry.d.ts","sourceRoot":"","sources":["geometry.ts"],"names":[],"mappings":"AAAA,MAAM,WAAW,IAAI;IACnB,KAAK,EAAE,MAAM,CAAA;IACb,MAAM,EAAE,MAAM,CAAA;CACf;AAED,wBAAgB,IAAI,CAAC,CAAC,EAAE,IAAI,GAAG,MAAM,CAEpC;AAED,wBAAgB,SAAS,CAAC,CAAC,EAAE,IAAI,GAAG,MAAM,CAEzC"}
```

The map is one line of JSON. Read the fields in order:

- `"version":3` is the version of the source map format.
- `"file":"geometry.d.ts"` names the declaration that this map describes.
- `"sourceRoot":""` is a prefix for the source paths, empty here because the source sits in the same folder.
- `"sources":["geometry.ts"]` names the original TypeScript. This is the link that lets Go to Definition land in `geometry.ts`.
- `"names":[]` would list renamed identifiers, and it is empty because the declaration keeps every name.
- `"mappings"` is the encoded position data. The semicolons split it into one group per line of the `.d.ts`, six groups for its six lines of code. Each segment between commas maps one position in that line to a line and column in `geometry.ts`.

You never decode `mappings` by hand, because the editor does it. The two files form a chain, in which the `.d.ts` points at the `.d.ts.map` and the `.d.ts.map` points at the `.ts`.

```quiz
id: declmap-sources
question: "In a `.d.ts.map`, what does the `sources` field point at, and why does it matter?"
options:
  - text: "The original `.ts` file, because Go to Definition needs it to jump from the declaration into the real source"
    correct: true
  - "The compiled `.js` file, because a debugger reads the map to step through the running code"
  - "The `node_modules` folder, because the map records where the package is installed"
  - "Every file that imports the declaration, because the editor uses the map to find references"
explain: "`sources` names the TypeScript that the `.d.ts` came from. An editor reads it to turn a position in the declaration into a position in your source, so following a type lands on the implementation instead of the generated declaration."
```

## Beside a runtime source map

A declaration map has an older relative, the *source map*. `--sourceMap` emits a `.js.map` that links the running JavaScript back to the TypeScript, so that the Chrome or Node debugger shows `.ts` line numbers and steps through your real code. Add it to the build to see both maps side by side:

```console runnable
$ tsc --declaration --declarationMap --sourceMap geometry.ts

$ ls
geometry.d.ts
geometry.d.ts.map
geometry.js
geometry.js.map
geometry.ts

$ tail -1 geometry.js
//# sourceMappingURL=geometry.js.map
```

`geometry.js.map` is the new file, and the last line of `geometry.js` names it the same way that `geometry.d.ts` names its own map. The two maps follow the same format and point back at the same `.ts`, but they serve different tools:

| Flag | Map | Linked from | Points back to | Used by |
| --- | --- | --- | --- | --- |
| `--sourceMap` | `geometry.js.map` | `geometry.js` | `geometry.ts` | a debugger that steps through running code |
| `--declarationMap` | `geometry.d.ts.map` | `geometry.d.ts` | `geometry.ts` | an editor that follows a type to its source |

A library that ships the `.js`, the `.d.ts`, both maps and the `.ts` sources lets a user step into its code at runtime and jump into it from a type. Declaration maps help most in a monorepo with project references, where one package often navigates into the types of another and you want those jumps to land on source. [[building-and-bundling]] covers source maps in more depth.

```quiz
id: declmap-vs-sourcemap
question: "How does a declaration map (`--declarationMap`) differ from a source map (`--sourceMap`)?"
options:
  - text: "A declaration map links a `.d.ts` back to the source for an editor, while a source map links a `.js` back to the source for a debugger"
    correct: true
  - "They are the same file with two names, because both follow the same format"
  - "A declaration map is for the runtime and a source map is for types, because the declaration describes running code"
  - "A declaration map removes the need to emit a `.d.ts`, because the editor can read the `.ts` directly"
explain: "Both map generated output back to the `.ts`, but for different tools. `--sourceMap` serves a debugger that steps through the compiled `.js`, and `--declarationMap` serves an editor that follows a type from a `.d.ts` into the source that it came from."
```

```mistakes
- **Shipping a declaration map but not the `.ts` sources.** The map points at `geometry.ts`. If that file is not in the package, Go to Definition has nothing to open, and the map is useless. Ship the sources that the map names.
- **Expecting a declaration map to affect the runtime.** Only the editor uses it. It changes navigation, never what the code does or how fast it loads.
- **Confusing it with a source map.** `--sourceMap` is for debugging the running JavaScript, and `--declarationMap` is for navigating types. A library often wants both.
- **Turning it on for an app that you do not publish.** Declaration maps help the users of a package navigate into it. For an application that ships no types, they are only extra files.
```

## Practice

```task
id: declmap-emit
title: Emit a declaration map and find its links
goal: |
  Work in `~/lab/declaration-files/map-task`. The setup writes a `counter.ts` library. Compile it with declarations and declaration maps, so that `counter.d.ts`, `counter.d.ts.map` and `counter.js` are all produced.

  The check runs `tsc --declaration --declarationMap counter.ts` and prints `ok` only if `counter.d.ts.map` exists. A second check looks for `sourceMappingURL=counter.d.ts.map` in `counter.d.ts`. The output of the first check must be exactly:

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
  - 'Turn on both flags, `--declaration --declarationMap`.'
  - 'The command is `tsc --declaration --declarationMap counter.ts`.'
  - 'Afterward a `counter.d.ts.map` sits beside `counter.d.ts`.'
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
  Work in `~/lab/declaration-files/source-task`. The setup writes a `mathx.ts` library. Emit its declaration and its declaration map, and confirm that `mathx.d.ts.map` names `mathx.ts` in its `sources` field, the link that makes Go to Definition land on the original source.

  The check runs `tsc --declaration --declarationMap mathx.ts` and prints `linked` only if the map contains `"sources":["mathx.ts"]`. A second check confirms that `mathx.d.ts.map` exists. The output of the first check must be exactly:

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
  - 'The map is JSON, and its `sources` array holds `"mathx.ts"`.'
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
