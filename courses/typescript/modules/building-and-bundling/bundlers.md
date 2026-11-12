---
id: bundlers
title: "Bundlers"
summary: "A bundler follows your imports and produces one file, which `tsc` never does — concatenating the modules, dropping the code nothing uses, and optionally minifying what is left. This lesson builds real bundles with esbuild: it collapses a two-file project into one runnable file, tree-shakes a dead export out of the output, and shrinks a file by half with `--minify`. It also pins down the one thing esbuild does *not* do — it strips types without checking them — which is why the standard pipeline pairs a bundler for the build with `tsc --noEmit` for the types."
minutes: 26
objectives:
  - "Explain why a bundler exists where `tsc` stops: one file, not many"
  - "Bundle a multi-file project into one file with esbuild"
  - "See a bundler tree-shake an unused export out of the output"
  - "Shrink output with `--minify`"
  - "Know that esbuild strips types without checking, so `tsc` still runs"
  - "Know when a bundler helps and when it is the wrong choice"
sources:
  - title: "esbuild: Getting Started"
    url: https://esbuild.github.io/getting-started/
  - title: "esbuild API: Bundle"
    url: https://esbuild.github.io/api/#bundle
  - title: "MDN: Tree shaking"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Tree_shaking
resources:
  - title: "esbuild: Content Types — TypeScript"
    url: https://esbuild.github.io/content-types/#typescript
    kind: docs
    note: "How esbuild handles `.ts`: it strips the type annotations and never type-checks, which is the key fact behind pairing it with a separate `tsc --noEmit` pass."
  - title: "tsup"
    url: https://tsup.egoist.dev/
    kind: tool
    note: "A zero-config wrapper over esbuild that adds `.d.ts` output and dual-format builds in one command. The easy on-ramp when the raw esbuild flags here get repetitive."
  - title: "Rollup"
    url: https://rollupjs.org/
    kind: tool
    note: "The bundler most libraries use for their published output, strong on tree-shaking and clean ESM. Slower than esbuild but the usual choice when the artifact is a package others import."
---

## Where tsc stops

The previous lesson showed `tsc` emitting one file per module, with the `import` lines left in place. For code that runs under Node that is fine. But the moment you need a single file — a script for the browser, a CLI you hand someone as one download, a serverless function uploaded as one blob — that web of linked files is a liability. Something has to walk the imports, pull every reachable module into one file, and resolve the links at build time instead of load time. That is **bundling**, and `tsc` does not do it.

A bundler does three things a compiler does not: it **concatenates** every imported module into one output, it **tree-shakes** — drops exports nothing imports — and it can **minify**, rewriting the code shorter. This lesson uses [esbuild](https://esbuild.github.io/), which is fast and has no configuration to speak of. Install it into your sandbox (pinned to the version these examples were captured with):

```console runnable
$ npm install -g esbuild@0.28.2

added 2 packages in 3s
```

```console runnable
$ esbuild --version
0.28.2
```

The count and timing of the install will vary; the version will not.

## One file out

Take the same two-module project from the last lesson — an entry point importing a helper — and bundle it:

```console runnable
$ mkdir -p ~/lab/building-and-bundling/bundle/src

$ cd ~/lab/building-and-bundling/bundle

$ cat > src/slug.ts <<'EOF'
export function slugify(title: string): string {
  return title.toLowerCase().replace(/\s+/g, "-")
}
EOF

$ cat > src/index.ts <<'EOF'
import { slugify } from "./slug.js"
console.log(slugify("Hello World"))
EOF

$ esbuild src/index.ts --bundle --format=esm --outfile=dist/bundle.js

  dist/bundle.js  148b 

⚡ Done in 22ms
```

`--bundle` tells esbuild to follow the imports; `--format=esm` asks for ES-module output; `--outfile` names the single file to write. The summary line shows the output file and its size. Read what it produced:

```console runnable
$ cat dist/bundle.js
// src/slug.ts
function slugify(title) {
  return title.toLowerCase().replace(/\s+/g, "-");
}

// src/index.ts
console.log(slugify("Hello World"));
```

Both modules are now in one file, in dependency order, with the `import` gone — esbuild resolved it at build time and inlined `slug.ts` ahead of the code that uses it. The `// src/slug.ts` comments mark where each original module went. It runs as a single file:

```console runnable
$ node dist/bundle.js
hello-world
```

Compare this to the last lesson's `dist`, which had two files and a live `import` between them. Same source, a different shape of output, because the tool's job is different: `tsc` preserves the module structure, a bundler collapses it.

```quiz
id: bun-what-bundling-is
question: "What does `--bundle` make esbuild do that `tsc` does not?"
options:
  - text: "Follow the imports and inline every reachable module into one output file"
    correct: true
  - "Type-check the project more strictly before emitting"
  - "Emit a separate `.d.ts` file for each module"
  - "Preserve every import so the runtime resolves them at load time"
explain: "Bundling walks the import graph and combines the modules into a single file, resolving the imports at build time. `tsc` does the opposite: it keeps each module separate and leaves the imports for the runtime."
```

## Tree-shaking drops dead code

Because a bundler sees the whole import graph, it knows which exports are actually reached. Anything no one imports is **dead code**, and the bundler leaves it out. Add an unused export and watch it vanish:

```console runnable
$ mkdir -p ~/lab/building-and-bundling/shake/src

$ cd ~/lab/building-and-bundling/shake

$ cat > src/lib.ts <<'EOF'
export function used(): string {
  return "I am used"
}
export function neverCalled(): string {
  return "dead code"
}
EOF

$ cat > src/index.ts <<'EOF'
import { used } from "./lib.js"
console.log(used())
EOF

$ esbuild src/index.ts --bundle --format=esm --outfile=dist/out.js

  dist/out.js  94b 

⚡ Done in 5ms
```

```console runnable
$ cat dist/out.js
// src/lib.ts
function used() {
  return "I am used";
}

// src/index.ts
console.log(used());
```

`neverCalled` is gone. The entry point imports only `used`, so the bundler kept that and dropped the other function — it never reaches the output at all:

```console runnable
$ grep -c "neverCalled" dist/out.js
0
```

This is why bundled output for an application can be much smaller than the sum of its source: every unreferenced helper, every unused branch of a library, is pruned.

## Minify

Tree-shaking removes whole functions; `--minify` shrinks what remains — stripping whitespace, shortening local names, collapsing the code onto one line. Build a file twice, plain and minified, and compare:

```console runnable
$ mkdir -p ~/lab/building-and-bundling/minify

$ cd ~/lab/building-and-bundling/minify

$ cat > app.ts <<'EOF'
export function greet(who: string): string {
  const greeting = "Hello, " + who + "!"
  return greeting
}
console.log(greet("world"))
EOF

$ esbuild app.ts --bundle --format=esm --outfile=plain.js

  plain.js  144b 

⚡ Done in 4ms

$ esbuild app.ts --bundle --format=esm --minify --outfile=min.js

  min.js  80b 

⚡ Done in 3ms

$ wc -c plain.js min.js
     144 plain.js
      80 min.js
     224 total
```

```console runnable
$ cat min.js
function n(e){return"Hello, "+e+"!"}console.log(n("world"));export{n as greet};
```

The minified file is a little over half the size. The parameter `who` became `e`, the local `greeting` was inlined away, and it is all on one line. It behaves identically — minification only changes how the code is written, never what it does.

## The catch: esbuild does not type-check

Here is the one fact that shapes every real build: **esbuild strips the types, it does not check them.** It treats a `.ts` file as JavaScript with some extra syntax to delete, and it is happy to bundle code that `tsc` would reject outright. Give it a file with a plain type error:

```console runnable
$ mkdir -p ~/lab/building-and-bundling/notypes

$ cd ~/lab/building-and-bundling/notypes

$ cat > bad.ts <<'EOF'
const n: number = "clearly a string"
export const out = n
EOF

$ esbuild bad.ts --bundle --format=esm --outfile=out.js

  out.js  69b 

⚡ Done in 3ms
```

```console runnable
$ cat out.js
// bad.ts
var n = "clearly a string";
var out = n;
export {
  out
};
```

esbuild bundled it without a word of complaint — the `: number` annotation was simply erased. The error `tsc` would have caught is still there, waiting at runtime:

```console runnable
$ tsc --noEmit bad.ts
bad.ts(1,7): error TS2322: Type 'string' is not assignable to type 'number'.
```

This is why a project that bundles with esbuild still runs `tsc`. The two have split the compiler's job in half: **`tsc --noEmit` checks the types**, and **esbuild produces the fast bundle**. In CI you run both — the type-check gate from the last lesson, plus the bundle — and neither replaces the other. A bundle that is fast but unchecked is not a build you can trust.

```quiz
id: bun-no-typecheck
question: "esbuild bundles a file that has an obvious type error, with no warning. What does that tell you about a bundler-based build?"
options:
  - text: "The bundler only strips types; you still need `tsc --noEmit` to actually check them"
    correct: true
  - "esbuild has a bug — bundlers normally type-check"
  - "The type error was not real, since the bundle succeeded"
  - "You no longer need `tsc` once you use a bundler"
explain: "esbuild deletes type annotations without checking them, so it will happily bundle code `tsc` rejects. The types still have to be checked by a separate `tsc --noEmit` pass; the bundler and the type-checker each do half the job."
```

## tsup, Rollup, and when not to bundle

esbuild is one bundler among several, and the raw flags get repetitive. Two tools you will meet:

- **tsup** wraps esbuild with sensible defaults and adds what esbuild lacks — `.d.ts` output and dual ESM/CJS builds — in one zero-config command. A typical call is just `tsup src/index.ts --format esm,cjs --dts`. It is the easy on-ramp once the bare esbuild flags here start to pile up.
- **Rollup** is slower than esbuild but produces especially clean, well-tree-shaken ESM, and it is what many published libraries use for their release build.

And one judgement that matters more than the choice of tool: **a library you publish usually should not be bundled.** When you ship a package to npm, the consumer's own bundler wants to see your separate modules so it can tree-shake across the boundary and pull in only what their app uses. Bundling and minifying your library first hides that structure and often makes their final app *larger*. Bundle an application — the thing that actually runs — and leave a library as the per-module output `tsc` produces. [[publishing-a-package]] returns to this when it sets up a package for release.

```mistakes
- **Bundling instead of type-checking.** esbuild strips types without checking them. A green bundle says nothing about type safety; keep a `tsc --noEmit` pass in the build.
- **Bundling a library you publish.** The consumer's bundler tree-shakes best when it sees your separate modules. Bundle apps, ship libraries unbundled.
- **Minifying code you then try to debug.** Minified names and one-line output are unreadable in a stack trace. Pair minified output with a source map — the next lessons cover those.
- **Assuming the bundler resolves Node built-ins for the browser.** Bundling a Node script for the browser pulls in `fs`, `path` and friends that do not exist there. A bundle targets one platform; pick it with `--platform`.
```

## Practice

```task
id: bun-bundle-one-file
title: Bundle two modules into one
goal: |
  Work in `~/lab/building-and-bundling/task-bundle`. Put a helper in `src/math.ts` that exports `square(n: number): number`, and an entry `src/index.ts` that imports it and logs `square(9)`. Install esbuild, then bundle `src/index.ts` into `dist/app.js` with `--bundle --format=esm`.

  The bundle must be one file that runs and prints:

  ```
  81
  ```
setup: |
  mkdir -p /home/learner/lab/building-and-bundling/task-bundle/src
  npm install -g esbuild@0.28.2 >/dev/null 2>&1
hints:
  - 'Install the bundler with `npm install -g esbuild@0.28.2`.'
  - 'Bundle with `esbuild src/index.ts --bundle --format=esm --outfile=dist/app.js`.'
  - 'Run the single output with `node dist/app.js`.'
checks:
  - name: The bundle is a single file
    run: cd /home/learner/lab/building-and-bundling/task-bundle && test -f dist/app.js && echo ok
    expect: ok
  - name: The bundle inlined the helper (no live import left)
    run: cd /home/learner/lab/building-and-bundling/task-bundle && grep -c "from \"./math" dist/app.js
    expect: "0"
  - name: Running the one file prints the result
    run: cd /home/learner/lab/building-and-bundling/task-bundle && node dist/app.js
    expect: "81"
solution: |
  mkdir -p ~/lab/building-and-bundling/task-bundle/src
  cd ~/lab/building-and-bundling/task-bundle
  npm install -g esbuild@0.28.2 >/dev/null 2>&1
  cat > src/math.ts <<'EOF'
  export function square(n: number): number {
    return n * n
  }
  EOF
  cat > src/index.ts <<'EOF'
  import { square } from "./math.js"
  console.log(square(9))
  EOF
  esbuild src/index.ts --bundle --format=esm --outfile=dist/app.js
  node dist/app.js
```

```task
id: bun-tree-shake
title: Tree-shake a dead export
goal: |
  Work in `~/lab/building-and-bundling/task-shake`. In `src/lib.ts` export two functions, `keep(): string` and `drop(): string`. In `src/index.ts` import only `keep` and log it. Install esbuild and bundle `src/index.ts` into `dist/out.js`.

  Confirm the bundler dropped `drop` from the output — it must not appear in `dist/out.js`:

  ```
  shaken
  ```
setup: |
  mkdir -p /home/learner/lab/building-and-bundling/task-shake/src
  npm install -g esbuild@0.28.2 >/dev/null 2>&1
hints:
  - 'Import only `keep` in the entry file; never reference `drop`.'
  - 'Bundle with `esbuild src/index.ts --bundle --format=esm --outfile=dist/out.js`.'
  - 'Grep the output for `drop`; a tree-shaken build has zero matches.'
checks:
  - name: The used export survives
    run: cd /home/learner/lab/building-and-bundling/task-shake && grep -q "keep" dist/out.js && echo ok
    expect: ok
  - name: The unused export was shaken out
    run: cd /home/learner/lab/building-and-bundling/task-shake && test "$(grep -c drop dist/out.js)" = "0" && echo shaken
    expect: shaken
solution: |
  mkdir -p ~/lab/building-and-bundling/task-shake/src
  cd ~/lab/building-and-bundling/task-shake
  npm install -g esbuild@0.28.2 >/dev/null 2>&1
  cat > src/lib.ts <<'EOF'
  export function keep(): string {
    return "kept"
  }
  export function drop(): string {
    return "removed"
  }
  EOF
  cat > src/index.ts <<'EOF'
  import { keep } from "./lib.js"
  console.log(keep())
  EOF
  esbuild src/index.ts --bundle --format=esm --outfile=dist/out.js
  grep -c drop dist/out.js
```
