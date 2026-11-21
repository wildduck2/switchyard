---
id: bundlers
title: "Bundlers"
summary: "A bundler follows your imports and produces one file, which `tsc` never does. It joins the modules, drops the code that nothing uses and can minify what is left. This lesson builds real bundles with esbuild. It turns a project of two files into one file that runs, tree-shakes an unused export out of the output and shrinks a file to about half its size with `--minify`. It also shows what esbuild leaves out. It strips types without checking them, which is why the usual pipeline pairs a bundler for the build with `tsc --noEmit` for the types."
minutes: 26
objectives:
  - "Explain why a bundler takes over where `tsc` stops, with one file instead of many"
  - "Bundle a project of several files into one file with esbuild"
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
  - title: "esbuild: Content Types, TypeScript"
    url: https://esbuild.github.io/content-types/#typescript
    kind: docs
    note: "How esbuild handles `.ts`. It strips the type annotations and never type-checks, which is why it needs a separate `tsc --noEmit` pass."
  - title: "tsup"
    url: https://tsup.egoist.dev/
    kind: tool
    note: "A wrapper over esbuild that adds `.d.ts` output and builds in two formats in one command, with no config. Its README now says that it is no longer actively maintained and points to tsdown."
  - title: "Rollup"
    url: https://rollupjs.org/
    kind: tool
    note: "A bundler that many libraries use for their published output, strong on tree-shaking and clean ESM. It is slower than esbuild, and a common choice when the output is a package that other people import."
---

## Where tsc stops

The previous lesson showed `tsc` emitting one file per module, with the `import` lines left in place. For code that runs under Node, that is fine. Some code has to ship as a single file, such as a script for the browser, a CLI that you hand someone as one download or a serverless function uploaded as one file. There, the web of linked files is a problem. Something has to walk the imports, pull every module that they reach into one file and resolve the links at build time instead of load time. That is *bundling*, and `tsc` does not do it.

A bundler does three things that a compiler does not. It joins every imported module into one output. It *tree-shakes*, which means that it drops the exports that nothing imports. It can also *minify*, which rewrites the code to be shorter. This lesson uses [esbuild](https://esbuild.github.io/), which is fast and needs almost no configuration. Install it in your sandbox, pinned to the version that these examples were captured with.

```console runnable
$ npm install -g esbuild@0.28.2

added 2 packages in 3s
```

```console runnable
$ esbuild --version
0.28.2
```

`npm install -g` installs the package for the whole machine and puts the `esbuild` command on the path. It prints how many packages it added and how long that took. esbuild comes as two packages, the `esbuild` package and a binary for your platform. The count and the time can vary, but the version does not, and `esbuild --version` prints `0.28.2`.

## One file out

Take the same project of two modules from the last lesson, an entry point that imports a helper, and bundle it.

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

`--bundle` tells esbuild to follow the imports, `--format=esm` asks for ES module output and `--outfile` names the single file to write. The `mkdir`, `cd` and `cat` commands print nothing. esbuild prints a short report:

- `dist/bundle.js  148b` is the file that it wrote and its size, 148 bytes.
- `⚡ Done in 22ms` is how long the build took. The time changes from run to run.

Read what it produced.

```console runnable
$ cat dist/bundle.js
// src/slug.ts
function slugify(title) {
  return title.toLowerCase().replace(/\s+/g, "-");
}

// src/index.ts
console.log(slugify("Hello World"));
```

Both modules are now in one file, in dependency order, and the `import` is gone. esbuild resolved it at build time and placed the code of `slug.ts` ahead of the code that uses it. The `// src/slug.ts` and `// src/index.ts` comments mark where each original module went. The types are erased, and esbuild added semicolons. It runs as a single file.

```console runnable
$ node dist/bundle.js
hello-world
```

`node dist/bundle.js` prints `hello-world`, the same result as the build from the last lesson.

That build had two files in `dist` and an `import` between them. The source is the same, but the output has a different shape, because the tools do different jobs. `tsc` keeps the module structure, and a bundler collapses it.

```quiz
id: bun-what-bundling-is
question: "What does `--bundle` make esbuild do that `tsc` does not?"
options:
  - text: "Follow the imports and inline every module that they reach into one output file, because that is what bundling means"
    correct: true
  - "Type-check the project more strictly, because a bundler checks before it emits"
  - "Emit a `.d.ts` file for each module, because bundling produces declarations"
  - "Keep every import for the runtime, because `--bundle` resolves imports at load time"
explain: "Bundling walks the import graph and combines the modules into a single file, resolving the imports at build time. `tsc` does the opposite. It keeps each module separate and leaves the imports for the runtime."
```

## Tree-shaking drops unused code

A bundler sees the whole import graph, so it knows which exports the code reaches. Anything that no one imports is *dead code*, and the bundler leaves it out. Add an unused export and watch it disappear.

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

The build commands print nothing until esbuild reports `dist/out.js  94b` and the build time. `neverCalled` is gone from the output. The entry point imports only `used`, so the bundler kept that function and dropped the other one. `grep -c` counts the lines that contain a word, and it confirms that the name never reaches the output.

```console runnable
$ grep -c "neverCalled" dist/out.js
0
```

`grep -c` prints `0`, because no line of `dist/out.js` mentions `neverCalled`. This is why the bundle for an application can be much smaller than the sum of its source. Every helper that nothing references and every unused part of a library is dropped.

## Minify

Tree-shaking removes whole functions, and `--minify` shrinks what remains. It strips whitespace, shortens local names and puts the code on one line. Build a file twice, plain and minified, and compare the sizes.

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

The two builds report `plain.js  144b` and `min.js  80b`, each with its build time. `wc -c` counts the bytes in each file. It prints 144 for `plain.js`, 80 for `min.js` and 224 for the `total` of both. Now read the minified file.

```console runnable
$ cat min.js
function n(e){return"Hello, "+e+"!"}console.log(n("world"));export{n as greet};
```

The minified file is a little over half the size. The function `greet` became `n`, and its parameter `who` became `e`. The local `greeting` was inlined into the `return`, and the code is all on one line. `export{n as greet}` still exports the function under its real name, so code that imports `greet` keeps working. The file behaves the same, because minification changes how the code is written, not what it does.

## The catch, esbuild does not type-check

One fact shapes every real build. esbuild strips the types, and it does not check them. It treats a `.ts` file as JavaScript with some extra syntax to delete, and it bundles code that `tsc` would reject. Give it a file with a plain type error.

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

esbuild reports `out.js  69b` and the build time, with no complaint. The `: number` annotation was erased. esbuild also turned the top-level `const` into `var` and gathered the exports into one `export` list at the end, which it does when it bundles. The error that `tsc` would have caught is still in the code, and it shows up only at runtime.

```console runnable
$ tsc --noEmit bad.ts
bad.ts(1,7): error TS2322: Type 'string' is not assignable to type 'number'.
```

`tsc --noEmit bad.ts` reports `TS2322` at line 1, column 7, where the name `n` starts. The string does not fit the `number` annotation.

This is why a project that bundles with esbuild still runs `tsc`. The two split the work of the compiler. `tsc --noEmit` checks the types, and esbuild produces the fast bundle. In CI, you run both, the type check from the last lesson and the bundle, and neither replaces the other. A bundle that is fast but unchecked is not a build that you can trust.

```quiz
id: bun-no-typecheck
question: "esbuild bundles a file that has an obvious type error, with no warning. What does that tell you about a build that uses a bundler?"
options:
  - text: "You still need `tsc --noEmit`, because the bundler only strips the types and never checks them"
    correct: true
  - "esbuild has a bug, because bundlers normally type-check"
  - "The type error was not real, because the bundle succeeded"
  - "You no longer need `tsc`, because the bundler replaces it"
explain: "esbuild deletes type annotations without checking them, so it bundles code that `tsc` rejects. A separate `tsc --noEmit` pass still has to check the types. The bundler and the type checker each do half the job."
```

## tsup, Rollup and when not to bundle

esbuild is one bundler among several, and its raw flags get repetitive. You will meet two other tools.

- **tsup** wraps esbuild with defaults and adds what esbuild lacks, which is `.d.ts` output and builds in both ESM and CommonJS, in one command with no config. A typical call is `tsup src/index.ts --format esm,cjs --dts`. Many projects still use it, but its README now says that it is no longer actively maintained and points to tsdown, a similar tool built on the Rolldown bundler.
- **Rollup** is slower than esbuild but produces clean ESM with thorough tree-shaking, and many published libraries use it for their release build.

One judgment matters more than the choice of tool. A library that you publish usually should not be bundled. When you ship a package to npm, the bundler of the app that uses it wants to see your separate modules. Then it can tree-shake across the boundary and pull in only what the app uses. Bundling and minifying your library first hides that structure and often makes the final app larger. Bundle an application, the thing that runs, and leave a library as the output of `tsc` with one file per module. [[publishing-a-package]] returns to this when it sets up a package for release.

```mistakes
- **Bundling instead of type-checking.** esbuild strips types without checking them. A bundle that builds says nothing about type safety, so keep a `tsc --noEmit` pass in the build.
- **Bundling a library that you publish.** The bundler of the app that uses your library tree-shakes best when it sees your separate modules. Bundle apps, and ship libraries unbundled.
- **Minifying code that you then try to debug.** Minified names and output on one line are unreadable in a stack trace. Pair minified output with a source map, which a later lesson in this module covers.
- **Bundling for the wrong platform.** esbuild targets the browser by default, so a Node script that imports `fs` fails with `Could not resolve "fs"`. Pass `--platform=node` for code that runs under Node, which leaves the imports of Node built-ins in place.
```

## Practice

```task
id: bun-bundle-one-file
title: Bundle two modules into one
goal: |
  Work in `~/lab/building-and-bundling/task-bundle`. Put a helper in `src/math.ts` that exports `square(n: number): number`, and an entry `src/index.ts` that imports it and logs `square(9)`. The setup installs esbuild, so bundle `src/index.ts` into `dist/app.js` with `--bundle --format=esm`.

  One check tests that `dist/app.js` exists and prints `ok`. Another counts the lines of `dist/app.js` that still import from `./math` and must print `0`. The last runs `node dist/app.js`, which must print exactly:

  ```
  81
  ```
setup: |
  mkdir -p /home/learner/lab/building-and-bundling/task-bundle/src
  npm install -g esbuild@0.28.2 >/dev/null 2>&1
hints:
  - 'The setup installs esbuild 0.28.2. If `esbuild --version` fails, install it with `npm install -g esbuild@0.28.2`.'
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
  Work in `~/lab/building-and-bundling/task-shake`. In `src/lib.ts`, export two functions, `keep(): string` and `drop(): string`. In `src/index.ts`, import only `keep` and log what it returns. The setup installs esbuild, so bundle `src/index.ts` into `dist/out.js`.

  One check looks for `keep` in `dist/out.js` and prints `ok`. Another counts the lines that mention `drop`, and when there are none, it must print exactly:

  ```
  shaken
  ```
setup: |
  mkdir -p /home/learner/lab/building-and-bundling/task-shake/src
  npm install -g esbuild@0.28.2 >/dev/null 2>&1
hints:
  - 'Import only `keep` in the entry file, and never reference `drop`.'
  - 'Bundle with `esbuild src/index.ts --bundle --format=esm --outfile=dist/out.js`.'
  - 'Count the lines with `grep -c drop dist/out.js`. A tree-shaken build has none.'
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
