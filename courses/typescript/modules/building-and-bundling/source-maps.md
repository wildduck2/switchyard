---
id: source-maps
title: "Source maps"
summary: "A source map leads a stack trace or a debugger from the compiled JavaScript back to the TypeScript line that you wrote. This lesson generates them three ways, a separate `.js.map` with `sourceMap`, an inline base64 map that carries the source with `inlineSourceMap` and `inlineSources`, and the `--sourcemap` flag of esbuild. It also covers where maps should go. Ship them so that the users of a library and your own error tracker can read real stack traces, but do not serve a map that exposes private source to the public web, because a map can hand over the original code."
minutes: 24
objectives:
  - "Explain what a source map links, and why a build needs one"
  - "Emit a separate `.js.map` with `sourceMap`"
  - "Embed the map and the source with `inlineSourceMap` and `inlineSources`"
  - "Generate a source map from esbuild"
  - "Decide when a map should ship and when it should not"
sources:
  - title: "TSConfig Reference: sourceMap"
    url: https://www.typescriptlang.org/tsconfig/#sourceMap
  - title: "TSConfig Reference: inlineSources"
    url: https://www.typescriptlang.org/tsconfig/#inlineSources
  - title: "MDN: Source map"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Source_map
resources:
  - title: "TSConfig Reference: inlineSourceMap"
    url: https://www.typescriptlang.org/tsconfig/#inlineSourceMap
    kind: reference
    note: "Emits the map as a base64 data URI at the end of the `.js` instead of a separate file. It is convenient in development, but it bloats the JavaScript that ships, so it is not for production."
  - title: "esbuild API: Source maps"
    url: https://esbuild.github.io/api/#sourcemap
    kind: docs
    note: "The source map modes of esbuild, `linked`, `inline`, `external` and `both`, and the `--sources-content` flag. It is the reference for the bundler half of this lesson."
---

## What a source map links

Compiled JavaScript does not look like the TypeScript that it came from. The types are erased, newer syntax may be rewritten, and a bundler may have renamed and reordered everything. So when the running code throws, the stack trace points at a line in the output, which may be minified onto one line, and that does not help you find the bug in your source.

A *source map* is a table that links each position in the output back to the line and column in the source that it came from. With one present, a debugger steps through your `.ts`, and a stack trace names your `.ts` line instead of the compiled one. It is the same idea as the declaration map from the last lesson, but for the runtime code instead of the types. That map points an editor at your source, and this one points a debugger at it.

## A separate .js.map

`"sourceMap": true` emits a `.js.map` beside each `.js`, and adds a comment to the JavaScript that tells the runtime where to find it.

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

The commands print nothing until `ls dist`, which lists `index.js` and its map, `index.js.map`. This folder has no `package.json` of its own, and the nearest one, `~/lab/package.json`, has no `type` field. So `nodenext` emits CommonJS here. The `.js` now ends with a pointer to its map.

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

The first lines are the CommonJS form that the dual build lesson explained, with `"use strict"`, the `__esModule` marker and the `exports.double` assignment. The last line, `//# sourceMappingURL=index.js.map`, is how a debugger finds the map. The map itself is JSON.

```console runnable
$ cat dist/index.js.map
{"version":3,"file":"index.js","sourceRoot":"","sources":["../src/index.ts"],"names":[],"mappings":";;;AAAA,gBAAuB,CAAS;IAC9B,OAAO,CAAC,GAAG,CAAC,CAAA;AACd,CAAC;AACD,OAAO,CAAC,GAAG,CAAC,MAAM,CAAC,EAAE,CAAC,CAAC,CAAA"}
```

It has the same fields as the declaration map from the last lesson. `"version":3` is the format version, and `"file":"index.js"` names the output that the map describes. `"sources":["../src/index.ts"]` points back at the source, and `"mappings"` is the compressed table of which output position matches which source position. Each `;` in `mappings` starts a new output line, so the three `;` at the start skip the three lines that `tsc` added at the top. You never read this by hand, because the debugger does. Note what the map does not contain, the text of your source. `sources` is a path, so the map is useful only if that `.ts` file is present at that path.

```quiz
id: smap-what-it-links
question: "A stack trace from minified, bundled output points at `bundle.js:1:4021`. What makes it point at your `.ts` line instead?"
options:
  - text: "A source map, because it links each output position back to the source line and column that it came from"
    correct: true
  - "The `.d.ts` declaration file, because it holds the signatures"
  - "A declaration map, because it links the `.d.ts` to the source"
  - "Running `tsc --noEmit` before shipping, because it checks the source"
explain: "A source map links compiled positions back to source positions, so a debugger or stack trace can name the original line. A declaration map does the same for types and navigation in an editor, not for runtime stack traces."
```

## Inline map, with the source inside

Keeping the `.ts` next to the `.js.map` takes care. For development, you can fold everything into the JavaScript itself. `inlineSourceMap` adds the map to the `.js` as a base64 data URI instead of a separate file. `inlineSources` puts the original source text inside that map, so that nothing outside the file is needed.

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

`ls dist` lists only `index.js`, with no `.js.map` this time. The map is carried inside `index.js`.

```console runnable
$ cat dist/index.js
"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.answer = void 0;
exports.answer = 42;
//# sourceMappingURL=data:application/json;base64,eyJ2ZXJzaW9uIjozLCJmaWxlIjoi…
```

`exports.answer = void 0;` declares the export first, and `exports.answer = 42;` sets it. The map is now a `data:application/json;base64,` URI, trimmed here, because the real line runs to over 300 characters. Decode it to see what it carries. `tail -n 1` takes the last line, `cut -d, -f2` keeps the part after the comma, `base64 -d` decodes it and `echo` ends the line.

```console runnable
$ tail -n 1 dist/index.js | cut -d, -f2 | base64 -d; echo
{"version":3,"file":"index.js","sourceRoot":"","sources":["../src/index.ts"],"names":[],"mappings":";;;AAAa,QAAA,MAAM,GAAW,EAAE,CAAA","sourcesContent":["export const answer: number = 42\n"]}
```

The decoded map has the usual fields, plus `sourcesContent`. Because `inlineSources` is on, that field holds the full text of `index.ts`, and `\n` is its final newline. Everything that a debugger needs travels in one file. That convenience is why it is wrong for production. It bloats the JavaScript that ships, and with `inlineSources`, it puts your whole source inside the deployed code. Inline maps are a development tool.

## Source maps from the bundler

A bundler needs source maps even more than the compiler does, because its output is the furthest from your source. esbuild emits one with `--sourcemap`.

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

esbuild reports two files this time, `dist/app.js` at 102 bytes and its map, `dist/app.js.map` at 213 bytes, and the build time. `ls dist` lists both. esbuild added the same kind of `sourceMappingURL` comment that the compiler does.

```console runnable
$ tail -n 2 dist/app.js
};
//# sourceMappingURL=app.js.map
```

`tail -n 2` prints the last two lines. `};` closes the `export` list of the bundle, and the comment names the map. Now read the map.

```console runnable
$ cat dist/app.js.map
{
  "version": 3,
  "sources": ["../app.ts"],
  "sourcesContent": ["export function triple(n: number): number {\n  return n * 3\n}\n"],
  "mappings": ";AAAO,SAAS,OAAO,GAAmB;AACxC,SAAO,IAAI;AACb;",
  "names": []
}
```

esbuild writes the map over several lines, but the fields are the ones that you saw from `tsc`. One difference matters. esbuild fills in `sourcesContent` by default, so this map carries the full text of `app.ts`, even without a flag like `inlineSources`. `--sources-content=false` leaves it out. Whichever tool produces your JavaScript, the method is the same, a `.map` file and a comment that points the debugger at it. esbuild also offers `--sourcemap=inline`, which puts the map inside the `.js`, and `--sourcemap=external`, which writes the `.map` file with no comment.

## Shipping maps responsibly

A source map is a convenience and a disclosure at once. It leads back to your original code, and with `sourcesContent`, it contains your original code. So the rule is about where a map is allowed to go.

- A library on npm should ship its maps and its source. People who debug into your package get real `.ts` stack traces, and the source is public anyway.
- A web app should generate maps but not always serve them to the public. The common practice is to upload them to your error tracking service, so that your own stack traces are readable, and keep them off the public server or behind access control. Otherwise, anyone can rebuild your source from the deployed site.
- An inline map with `inlineSources` should never ship to production. It puts the full source in the bytes that every user downloads.

The decision is not whether to make maps, because you almost always want them for debugging. It is who gets to see them. You answer it by choosing a separate `.map` that you can hold back or upload, instead of an inline one that you cannot. [[publishing-a-package]] covers preparing the files of a library for publishing, maps included.

```mistakes
- **Shipping a separate `.js.map` whose `.ts` is missing.** Without `sourcesContent`, the map refers to the source only by path. If that file is not deployed at that path, the map leads nowhere.
- **Using `inlineSourceMap` in production.** It bloats every file that you ship, and with `inlineSources`, it puts your source into the deployed code. Keep inline maps for development.
- **Serving the source maps of an app publicly by accident.** A map on a public server lets anyone rebuild your source, and an esbuild map carries the source text by default. Upload maps to your error tracker or put them behind access control, instead of deploying them openly.
- **Minifying without a map.** Minified output has no readable line structure. A stack trace into it means little unless a source map is there to translate it.
```

## Practice

```task
id: smap-emit-separate
title: Emit a separate source map
goal: |
  Work in `~/lab/building-and-bundling/task-smap`. Put `export function half(n: number): number` in `src/index.ts`, make it return `n / 2` and log `half(84)`. Write a `tsconfig.json` with `sourceMap` on, `rootDir` set to `src` and `outDir` set to `dist`. Build with `tsc -p .`.

  One check builds, tests that `dist/index.js.map` exists and prints `ok`. Another looks for `sourceMappingURL=index.js.map` in `dist/index.js`, and must print exactly:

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
  Work in `~/lab/building-and-bundling/task-inline`. Put `export const pi: number = 3.14159` in `src/index.ts`. Write a `tsconfig.json` with `inlineSourceMap` and `inlineSources` on. Build, and confirm that there is no separate `.map` file and that the map travels inside `index.js` as a base64 data URI.

  One check builds, tests that no `dist/index.js.map` exists and prints `ok`. Another looks for `sourceMappingURL=data:application/json;base64,` in `dist/index.js`, and must print exactly:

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
