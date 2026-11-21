---
id: top-level-await
title: "Top-level await"
summary: "`await` normally sits inside an `async` function, but it is also allowed at the top level of a module, a file with at least one `import` or `export`. In a plain script the compiler rejects it with `TS1375`, and the fix it names is to add an empty `export {}` that turns the file into a module. This lesson triggers that error, applies the fix and uses top-level await to set a module up before it exports. It also notes the one cost, which is that a module that awaits at the top level makes every module that imports it wait too."
minutes: 23
objectives:
  - "Use `await` at the top level of a module"
  - "Recognize the `TS1375` error for top-level await in a script"
  - "Turn a script into a module with `export {}` or any other `import` or `export`"
  - "Use top-level await to set a module up before it exports"
  - "Understand that importers wait for an awaiting module to finish evaluating"
sources:
  - title: "MDN: await (Top Level await)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/await#top_level_await
  - title: "TypeScript Release Notes: TypeScript 3.8 (Top-Level await)"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-8.html#top-level-await
resources:
  - title: "MDN: JavaScript Modules"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Modules
    kind: docs
    note: "What makes a file a module instead of a script. That difference decides whether top-level await is allowed."
  - title: "Node.js: Modules (Syntax Detection)"
    url: https://nodejs.org/api/packages.html#syntax-detection
    kind: reference
    note: "How Node decides that a file with no `type` field to go by is an ES module. Top-level `await` is one of the kinds of syntax it looks for, which is why Node runs `script.ts` from this lesson."
---

## `await` without an async function

Every `await` so far has been inside an `async` function. There is one other place where it is allowed, the top level of a module. Try it first in an ordinary script, a file with no imports or exports, and the compiler stops you:

```console runnable
$ mkdir -p ~/lab/async-await-and-concurrency/tla

$ cd ~/lab/async-await-and-concurrency/tla

$ cat > script.ts <<'EOF'
const answer = await Promise.resolve(42)
console.log(answer)
EOF

$ tsc --noEmit script.ts
script.ts(1,16): error TS1375: 'await' expressions are only allowed at the top level of a file when that file is a module, but this file has no imports or exports. Consider adding an empty 'export {}' to make this file a module.
```

`TS1375` is unusually helpful, because it says exactly what is wrong and how to fix it. The position `(1,16)` points at the `await`. A file with no `import` or `export` is a *script*, and top-level `await` is allowed only in a *module*. The fix it names is to add `export {}`, an export of nothing whose only job is to make the file a module.

Node runs `script.ts` anyway:

```console runnable
$ node script.ts
(node:26593) [MODULE_TYPELESS_PACKAGE_JSON] Warning: Module type of file:///home/learner/lab/async-await-and-concurrency/tla/script.ts is not specified and it doesn't parse as CommonJS.
Reparsing as ES module because module syntax was detected. This incurs a performance overhead.
To eliminate this warning, add "type": "module" to /home/learner/lab/package.json.
(Use `node --trace-warnings ...` to show where the warning was created)
42
```

The last line, `42`, is the output of the program. The four lines above it are a warning that Node writes to stderr. The `package.json` in `~/lab` has no `type` field, so Node first tries to run the file as CommonJS. Top-level `await` is not valid CommonJS, so Node looks for module syntax, finds the `await` and runs the file again as an ES module. The warning says that this second parse costs time, and that a `"type": "module"` field in `/home/learner/lab/package.json` would remove it. The last line suggests `--trace-warnings`, which prints the stack trace of the warning. You can leave the warning alone in this lab.

The compiler, with its default settings, treats the same file as a script. Setting the `moduleDetection` option to `force` makes the compiler treat every file as a module, and then `script.ts` compiles too.

## The fix is to make it a module

Add that one line and the same code compiles and runs:

```console runnable
$ cat > module.ts <<'EOF'
const answer = await Promise.resolve(42)
console.log(answer)

export {}
EOF

$ tsc --noEmit module.ts

$ echo "exit $?"
exit 0
```

`tsc` prints nothing now, because the file is a module and the top-level `await` is allowed. Run it and it prints the value:

```console runnable
$ node module.ts
(node:26594) [MODULE_TYPELESS_PACKAGE_JSON] Warning: Module type of file:///home/learner/lab/async-await-and-concurrency/tla/module.ts is not specified and it doesn't parse as CommonJS.
Reparsing as ES module because module syntax was detected. This incurs a performance overhead.
To eliminate this warning, add "type": "module" to /home/learner/lab/package.json.
(Use `node --trace-warnings ...` to show where the warning was created)
42
```

Node prints the same warning as for `script.ts`, because `~/lab/package.json` still has no `type` field, and then the value `42`.

`export {}` is the smallest change, but any real `import` or `export` does the same. If the file already imports something or exports a value, it is already a module and top-level await works. You need the empty `export {}` only when a file has nothing else to import or export.

```quiz
id: tla-script-error
question: "`const x = await fetchData()` at the top level of a file with no imports or exports gives `TS1375`. Why?"
options:
  - text: "The file is a script, not a module, and top-level await is allowed only in a module"
    correct: true
  - "`fetchData` is not marked `async`, because only async functions can be awaited"
  - "Top-level await is never allowed in TypeScript, because `await` needs an async function"
  - "`await` at the top level must be inside a `for` loop, because only a loop can wait"
explain: "Top-level `await` requires the file to be a module. A file with no `import` or `export` is a script, so the compiler rejects the `await` and suggests adding `export {}` to make it a module."
```

## Setting up a module before it exports

Top-level await is for setup that must finish before the module can be used, such as loading configuration, opening a connection or awaiting a dynamic `import`. Do the async work at the top level, and then export the ready value:

```console runnable
$ cat > init.ts <<'EOF'
async function loadSettings(): Promise<{ region: string }> {
  return { region: "eu-west" }
}

// Top-level await: the module pauses here until settings are ready
const settings = await loadSettings()
console.log("region:", settings.region)

export const region = settings.region
EOF

$ node init.ts
(node:26595) [MODULE_TYPELESS_PACKAGE_JSON] Warning: Module type of file:///home/learner/lab/async-await-and-concurrency/tla/init.ts is not specified and it doesn't parse as CommonJS.
Reparsing as ES module because module syntax was detected. This incurs a performance overhead.
To eliminate this warning, add "type": "module" to /home/learner/lab/package.json.
(Use `node --trace-warnings ...` to show where the warning was created)
region: eu-west
```

After the same warning, the program prints `region: eu-west`. The module awaits `loadSettings()` at the top level and then exports `region`, a plain string that is already resolved. A file that imports `region` from this module gets the finished value, never a pending promise, because the import waits for the top-level await of this module to complete first.

That waiting is the one cost to know. A module with top-level await becomes an *async module*, and every module that imports it pauses until its top-level awaits settle. For startup work that the importers depend on, that is right. For something slow that the exports do not need, it delays every importer, so keep top-level await for setup that the exports of the module require.

```quiz
id: tla-importers-wait
question: "Module `db.ts` runs `const conn = await connect()` at the top level and exports `conn`. What happens to a module that imports `conn`?"
options:
  - text: "It waits for the top-level await in `db.ts` to finish before its own code runs, and gets the resolved `conn`"
    correct: true
  - "It gets a pending `Promise` and must await it again, because exports are always promises"
  - "It fails to import, because a module with top-level await cannot be imported"
  - "It runs first, before `db.ts` finishes connecting, because imports do not wait"
explain: "A module with top-level await is an async module, and its importers wait for its top-level awaits to settle before they run. So the importer sees the resolved `conn`, at the cost of waiting until the connection is ready."
```

```mistakes
- **Using top-level await in a script.** The compiler reports `TS1375`. Add `export {}`, or any other `import` or `export`, to make the file a module.
- **Wrapping the code in an async function out of habit.** The old `(async () => { ... })()` wrapper, an async function that is called at once, still works. But in a module, top-level await is cleaner and lets you `export` the awaited result directly.
- **Awaiting something slow at the top level of a module.** Every importer waits for it. Keep top-level await for setup that importers depend on, and move other slow work into a function that they call when needed.
- **Assuming every module setting allows it.** Top-level await needs an ES module output and a recent target. With `module` set to `commonjs`, the compiler reports `TS1378`, which lists the `module` and `target` settings that allow it.
```

## Practice

```task
id: tla-make-module
title: Fix a top-level await error
goal: |
  Work in `~/lab/async-await-and-concurrency/tla`. Write `now.ts` with three parts:

  - A top-level `const ready = await Promise.resolve("ready")`.
  - A `console.log(ready)`.
  - An `export`, such as `export {}`, that makes the file a module.

  A second check looks for `export` and `await Promise.resolve` in `now.ts`. The output of `node now.ts` must be exactly:

  ```
  ready
  ```
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/tla
hints:
  - 'Top-level await needs the file to be a module.'
  - 'Add `export {}` at the end, because the file exports nothing else.'
  - 'Run it with `node now.ts`.'
checks:
  - name: It runs the top-level await
    run: cd /home/learner/lab/async-await-and-concurrency/tla && node now.ts
    expect: "ready"
  - name: It has an export and uses top-level await
    run: cd /home/learner/lab/async-await-and-concurrency/tla && grep -q 'export' now.ts && grep -q 'await Promise.resolve' now.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/async-await-and-concurrency/tla
  cat > now.ts <<'EOF'
  const ready = await Promise.resolve("ready")
  console.log(ready)

  export {}
  EOF
  node now.ts
```

```task
id: tla-script-rejected
title: Confirm a script rejects top-level await
goal: |
  Work in `~/lab/async-await-and-concurrency/tla`. Write `plain.ts` with two lines and no `import` or `export`:

  - `const v = await Promise.resolve(1)`
  - `console.log(v)`

  The check runs `tsc --noEmit plain.ts`, and its output must contain `TS1375`, which shows that the compiler rejects top-level await in a script.
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/tla
hints:
  - 'Do not add `export {}`, because the point is that a script is rejected.'
  - 'The error code is `TS1375`.'
  - 'Run `tsc --noEmit plain.ts` and read the error.'
checks:
  - name: The script is rejected with TS1375
    run: cd /home/learner/lab/async-await-and-concurrency/tla && tsc --noEmit plain.ts 2>&1 | grep -q 'TS1375' && echo found
    expect: found
solution: |
  cd ~/lab/async-await-and-concurrency/tla
  cat > plain.ts <<'EOF'
  const v = await Promise.resolve(1)
  console.log(v)
  EOF
  tsc --noEmit plain.ts
```
