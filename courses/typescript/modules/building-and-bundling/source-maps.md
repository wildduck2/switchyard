---
id: source-maps
title: "Source maps"
summary: "A source map is the thread that leads a stack trace or a debugger from the compiled JavaScript back to the TypeScript line you actually wrote, and this lesson generates them three ways: a separate `.js.map` with `sourceMap`, an inline base64 map carrying the source with `inlineSourceMap` and `inlineSources`, and esbuild's `--sourcemap`. It also draws the line the title promises — ship maps so a library's users and your own error tracker can read real stack traces, but do not serve a map that exposes private source to the public web, because a map hands over the original code."
minutes: 24
objectives:
  - "Explain what a source map links, and why a build needs one"
  - "Emit a separate `.js.map` with `sourceMap`"
  - "Embed the map and the source with `inlineSourceMap` and `inlineSources`"
  - "Generate a source map from esbuild"
  - "Decide when a map should ship and when it should not"
sources:
  - title: "TSConfig reference: sourceMap"
    url: https://www.typescriptlang.org/tsconfig/#sourceMap
  - title: "TSConfig reference: inlineSources"
    url: https://www.typescriptlang.org/tsconfig/#inlineSources
  - title: "MDN: Source map"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Source_map
resources:
  - title: "TSConfig reference: inlineSourceMap"
    url: https://www.typescriptlang.org/tsconfig/#inlineSourceMap
    kind: reference
    note: "Emits the map as a base64 data URI appended to the `.js` instead of a separate file — convenient in development, but it bloats the shipped JavaScript, so it is not for production."
  - title: "esbuild API: Source maps"
    url: https://esbuild.github.io/api/#sourcemap
    kind: docs
    note: "esbuild's source-map modes — linked, inline, external, and `both` — and how they differ from the compiler's. The reference for the bundler half of this lesson."
---

## What a source map links

Compiled JavaScript does not look like the TypeScript it came from: types are erased, newer syntax is downleveled, a bundler may have renamed and reordered everything. So when the running code throws, the stack trace points at a line in the *output* — which may be minified onto one line — and that is useless for finding the bug in your source.

A **source map** is a separate file of mappings that links each position in the output back to the exact line and column in the source it came from. With one present, a debugger steps through your `.ts`, and a stack trace names your `.ts` line instead of the compiled one. It is the same idea as the declaration map from the last lesson, but for the runtime code rather than the types: that one points an editor at your source, this one points a debugger at it.

## A separate .js.map

`"sourceMap": true` emits a `.js.map` beside each `.js` and appends a comment to the JavaScript telling the runtime where to find it:

```console runnable
$ mkdir -p ~/lab/building-and-bundling/smap/src

$ cd ~/lab/building-and-bundling/smap

$ cat > src/index.ts <<'EOF'
export function double(n: number): number {
  return n * 2
}
console.log(double(21))
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "rootDir": "src",
    "outDir": "dist",
    "sourceMap": true,
    "module": "nodenext",
    "target": "es2022"
  },
  "include": ["src"]
}
EOF

$ tsc -p .

$ ls dist
index.js
index.js.map
```

The `.js` now ends with a pointer to its map:

```console runnable
$ cat dist/index.js
"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.double = double;
function double(n) {
    return n * 2;
}
console.log(double(21));
//# sourceMappingURL=index.js.map
```

That last comment is how a debugger finds the map. The map itself is JSON — a version, the output file it describes, the sources it maps back to, and the `mappings` string of encoded positions:

```console runnable
$ cat dist/index.js.map
{"version":3,"file":"index.js","sourceRoot":"","sources":["../src/index.ts"],"names":[],"mappings":";;;AAAA,gBAAuB,CAAS;IAC9B,OAAO,CAAC,GAAG,CAAC,CAAA;AACd,CAAC;AACD,OAAO,CAAC,GAAG,CAAC,MAAM,CAAC,EAAE,CAAC,CAAC,CAAA"}
```

`sources` points at `../src/index.ts`, and the `mappings` field is the compressed table of which output position corresponds to which source position. You never read this by hand — the debugger does. Note what it does **not** contain here: the text of your source. `sources` is a *path*, so the map is only useful if that `.ts` file is actually present next to it.

```quiz
id: smap-what-it-links
question: "A stack trace from minified, bundled output points at `bundle.js:1:4021`. What makes it point at your `.ts` line instead?"
options:
  - text: "A source map, which links each output position back to the source line and column it came from"
    correct: true
  - "The `.d.ts` declaration file"
  - "A declaration map (`.d.ts.map`)"
  - "Running `tsc --noEmit` before shipping"
explain: "A source map links compiled positions back to source positions, so a debugger or stack trace can name the original line. A declaration map does the analogous thing for types and editor navigation, not for runtime stack traces."
```

## Inline map, with the source inside

Keeping the `.ts` next to the `.js.map` is fiddly. For development you can fold everything into the JavaScript itself: `inlineSourceMap` appends the map as a base64 data URI instead of a separate file, and `inlineSources` embeds the original source text *inside* that map, so nothing external is needed at all:

```console runnable
$ mkdir -p ~/lab/building-and-bundling/inlinemap/src

$ cd ~/lab/building-and-bundling/inlinemap

$ cat > src/index.ts <<'EOF'
export const answer: number = 42
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "rootDir": "src",
    "outDir": "dist",
    "inlineSourceMap": true,
    "inlineSources": true,
    "module": "nodenext",
    "target": "es2022"
  },
  "include": ["src"]
}
EOF

$ tsc -p .

$ ls dist
index.js
```

No `.js.map` this time — it is carried inside `index.js`:

```console runnable
$ cat dist/index.js
"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.answer = void 0;
exports.answer = 42;
//# sourceMappingURL=data:application/json;base64,eyJ2ZXJzaW9uIjozLCJmaWxlIjoi…
```

The map is now a `data:application/json;base64,…` URI, and because `inlineSources` is on, the base64 decodes to a map whose `sourcesContent` holds the text of `index.ts`. Everything a debugger needs travels in one file. That convenience is exactly why it is wrong for production: it bloats the shipped JavaScript and, with `inlineSources`, puts your entire source inside the deployed bundle. Inline maps are a development tool.

## Source maps from the bundler

A bundler needs source maps even more than the compiler does, because its output is the furthest from your source. esbuild emits one with `--sourcemap`:

```console runnable
$ mkdir -p ~/lab/building-and-bundling/esmap

$ cd ~/lab/building-and-bundling/esmap

$ cat > app.ts <<'EOF'
export function triple(n: number): number {
  return n * 3
}
EOF

$ esbuild app.ts --bundle --format=esm --sourcemap --outfile=dist/app.js

  dist/app.js      102b 
  dist/app.js.map  213b 

⚡ Done in 15ms

$ ls dist
app.js
app.js.map
```

esbuild wrote both the bundle and its map, and appended the same kind of `sourceMappingURL` comment the compiler does:

```console runnable
$ tail -n 2 dist/app.js
};
//# sourceMappingURL=app.js.map
```

So whichever tool produces your JavaScript, the source-map story is the same: a `.map` file and a comment that points the debugger at it. (esbuild also offers `--sourcemap=inline` and `--sourcemap=external` for the inline and no-comment variants.)

## Shipping maps responsibly

A source map is a convenience and a disclosure at once — it is, in effect, a map back to your original code, and with `sourcesContent` it *is* your original code. So the rule is about where a map is allowed to go:

- **A library on npm** should ship its maps (and its source). Consumers debugging into your package get real `.ts` stack traces, which is a courtesy, and the source is public anyway.
- **A web app** should generate maps but not necessarily serve them to the public. The common practice is to upload them to your error-tracking service (so *your* stack traces are readable) while keeping them off the public server, or behind access control — otherwise anyone can reconstruct your source from the deployed site.
- **Never ship an inline map with `inlineSources` to production.** That embeds the full source in the bytes every user downloads.

The decision is not "maps or no maps" — you almost always want them for debugging. It is *who gets to see them*, and you answer it by choosing a separate `.map` you can withhold or upload, rather than an inline one you cannot. Preparing a library's files for publish, maps included, is part of [[publishing-a-package]].

```mistakes
- **Shipping a separate `.js.map` whose `.ts` is missing.** Without `inlineSources`, the map only references the source by path. If that file is not deployed beside it, the map resolves to nothing.
- **Using `inlineSourceMap` in production.** It bloats every file you ship and, with `inlineSources`, bakes your source into the deployed bundle. Keep inline maps for development.
- **Serving app source maps publicly by accident.** A map on a public server lets anyone reconstruct your source. Upload maps to your error tracker, or gate them, rather than deploying them openly.
- **Minifying without a map.** Minified output has no readable line structure. A stack trace into it is meaningless unless a source map is there to translate it.
```

## Practice

```task
id: smap-emit-separate
title: Emit a separate source map
goal: |
  Work in `~/lab/building-and-bundling/task-smap`. Put `export function half(n: number): number` (returns `n / 2`) in `src/index.ts`, and log `half(84)`. Write a `tsconfig.json` with `sourceMap` on, `rootDir` `src`, `outDir` `dist`. Build with `tsc -p .`.

  After the build, `dist` must hold both `index.js` and `index.js.map`, and the JavaScript must end with a `sourceMappingURL` comment. Confirm:

  ```
  mapped
  ```
setup: |
  mkdir -p /home/learner/lab/building-and-bundling/task-smap/src
hints:
  - 'Set `"sourceMap": true` in `compilerOptions`.'
  - 'Build with `tsc -p .`.'
  - 'Check that `dist/index.js.map` exists and that `index.js` contains `sourceMappingURL`.'
checks:
  - name: The source map is emitted beside the JS
    run: cd /home/learner/lab/building-and-bundling/task-smap && tsc -p . && test -f dist/index.js.map && echo ok
    expect: ok
  - name: The JavaScript points at its map
    run: cd /home/learner/lab/building-and-bundling/task-smap && grep -q "sourceMappingURL=index.js.map" dist/index.js && echo mapped
    expect: mapped
solution: |
  mkdir -p ~/lab/building-and-bundling/task-smap/src
  cd ~/lab/building-and-bundling/task-smap
  cat > src/index.ts <<'EOF'
  export function half(n: number): number {
    return n / 2
  }
  console.log(half(84))
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "rootDir": "src",
      "outDir": "dist",
      "sourceMap": true,
      "module": "nodenext",
      "target": "es2022"
    },
    "include": ["src"]
  }
  EOF
  tsc -p .
  ls dist
```

```task
id: smap-inline
title: Fold the map into the file
goal: |
  Work in `~/lab/building-and-bundling/task-inline`. Put `export const pi: number = 3.14159` in `src/index.ts`. Write a `tsconfig.json` with `inlineSourceMap` and `inlineSources` on. Build, and confirm there is no separate `.map` file and the map rides inside `index.js` as a base64 data URI.

  Confirm the inline map is present and no separate file was written:

  ```
  inline-only
  ```
setup: |
  mkdir -p /home/learner/lab/building-and-bundling/task-inline/src
hints:
  - 'Turn on both `"inlineSourceMap": true` and `"inlineSources": true`.'
  - 'An inline build writes no `.js.map` file.'
  - 'The `index.js` contains `sourceMappingURL=data:application/json;base64,`.'
checks:
  - name: No separate map file exists
    run: cd /home/learner/lab/building-and-bundling/task-inline && tsc -p . && test ! -f dist/index.js.map && echo ok
    expect: ok
  - name: The map is inlined as a data URI
    run: cd /home/learner/lab/building-and-bundling/task-inline && grep -q "sourceMappingURL=data:application/json;base64," dist/index.js && echo inline-only
    expect: inline-only
solution: |
  mkdir -p ~/lab/building-and-bundling/task-inline/src
  cd ~/lab/building-and-bundling/task-inline
  cat > src/index.ts <<'EOF'
  export const pi: number = 3.14159
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "rootDir": "src",
      "outDir": "dist",
      "inlineSourceMap": true,
      "inlineSources": true,
      "module": "nodenext",
      "target": "es2022"
    },
    "include": ["src"]
  }
  EOF
  tsc -p .
  cat dist/index.js
```
