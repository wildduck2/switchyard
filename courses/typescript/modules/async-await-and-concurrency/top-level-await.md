---
id: top-level-await
title: "Top-level await"
summary: "`await` normally lives inside an `async` function, but it is also allowed at the top level of a *module* — a file with at least one `import` or `export`. In a plain script it is rejected with `TS1375`, and the fix the compiler names is to add an empty `export {}` to turn the file into a module. This lesson triggers that error, applies the fix, uses top-level await for real module initialisation, and notes the one cost: a module that awaits at the top level makes every module that imports it wait too."
minutes: 23
objectives:
  - "Use `await` at the top level of a module"
  - "Recognise the `TS1375` error for top-level await in a script"
  - "Turn a script into a module with `export {}` (or any import/export)"
  - "Use top-level await to initialise a module before it exports"
  - "Understand that importers wait for an awaiting module to finish evaluating"
sources:
  - title: "MDN: await — top level"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/await
  - title: "TypeScript 3.8 release notes: top-level await"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-8.html
resources:
  - title: "MDN: JavaScript modules"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Modules
    kind: docs
    note: "What makes a file a module versus a script — the distinction that decides whether top-level await is allowed."
  - title: "Node.js: ECMAScript modules"
    url: https://nodejs.org/api/esm.html
    kind: reference
    note: "How Node decides a file is an ES module and runs it — the runtime condition that lets top-level await execute."
---

## await without an async function

Every `await` so far has been inside an `async` function. There is one other place it is legal: the top level of a module. Try it in an ordinary script first — a file with no imports or exports — and the compiler stops you:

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

`TS1375` is unusually helpful: it tells you exactly what is wrong and how to fix it. A file with no `import` or `export` is a *script*, and top-level `await` is only allowed in a *module*. The remedy it names is to add an `export {}` — an export of nothing, whose only job is to make the file a module.

## The fix: make it a module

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

`tsc` is now silent — the file is a module, so the top-level `await` is legal. Run it and it executes:

```console runnable
$ node module.ts
42
```

`export {}` is the minimal change, but *any* real `import` or `export` does the same — if the file already imports something or exports a value, it is already a module and top-level await just works. You only reach for the empty `export {}` when a file genuinely has nothing else to export.

```quiz
id: tla-script-error
question: "`const x = await fetchData()` at the top level of a file with no imports or exports gives `TS1375`. Why?"
options:
  - text: "The file is a script, not a module; top-level await is only allowed in a module"
    correct: true
  - "`fetchData` is not marked `async`"
  - "Top-level await is never allowed in TypeScript"
  - "`await` must always be inside a `for` loop at the top level"
explain: "Top-level `await` requires the file to be a module. A file with no `import` or `export` is a script, so the compiler rejects the `await` and suggests adding `export {}` to make it a module."
```

## Using it for real: module initialisation

The point of top-level await is initialisation that must finish before the module is usable — loading config, opening a connection, awaiting a dynamic `import`. Do the async work at the top level, then export the ready value:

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
region: eu-west
```

The module awaits `loadSettings()` at the top level, then exports `region` — a plain string, already resolved. A file that imports `region` from this module gets the finished value, never a pending promise, because the import waits for this module's top-level await to complete first.

That waiting is the one cost to know. A module with top-level await becomes an **async module**: every module that imports it pauses until its top-level awaits settle. Used for real startup work that consumers genuinely depend on, that is exactly right. Used to await something slow and incidental, it delays everyone downstream — so keep top-level await for initialisation the module's exports actually require.

```quiz
id: tla-importers-wait
question: "Module `db.ts` runs `const conn = await connect()` at the top level and exports `conn`. What happens to a module that imports `conn`?"
options:
  - text: "It waits for `db.ts`'s top-level await to finish before its own code runs, and gets the resolved `conn`"
    correct: true
  - "It gets a pending `Promise` and must await it again"
  - "It fails to import, because modules cannot await"
  - "It runs first, before `db.ts` finishes connecting"
explain: "A module with top-level await is an async module: its importers wait for its top-level awaits to settle before they evaluate. So the importer sees the resolved `conn`, at the cost of being delayed until the connection is ready."
```

```mistakes
- **Using top-level await in a script.** `TS1375`. Add `export {}` (or any import/export) to make the file a module.
- **Reaching for an IIFE out of habit.** The old `(async () => { ... })()` wrapper still works, but in a module top-level await is cleaner and lets you `export` the awaited result directly.
- **Awaiting something slow at module top level.** Every importer waits for it. Keep top-level await for initialisation consumers depend on; defer incidental slow work into a function they call when needed.
- **Assuming every runtime allows it.** Top-level await needs an ES module and a recent enough target. In a module that compiles to CommonJS it is not available; the file must be ESM.
```

## Practice

```task
id: tla-make-module
title: Fix a top-level await error
goal: |
  Work in `~/lab/async-await-and-concurrency/tla`. Write `now.ts` that uses top-level `await` to resolve a value — `const ready = await Promise.resolve("ready")` — and prints it. Make it a module so it compiles, and confirm it runs.

  The output must be exactly:

  ```
  ready
  ```
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/tla
hints:
  - 'Top-level await needs the file to be a module.'
  - 'Add `export {}` at the end if the file exports nothing else.'
  - 'Run it with `node now.ts`.'
checks:
  - name: It runs the top-level await
    run: cd /home/learner/lab/async-await-and-concurrency/tla && node now.ts
    expect: "ready"
  - name: It is a module (has an export) and uses top-level await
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
  Still in `~/lab/async-await-and-concurrency/tla`, write `plain.ts` containing exactly `const v = await Promise.resolve(1)` and a `console.log(v)` — and NO import or export. Confirm the compiler rejects it with `TS1375`, proving a script cannot use top-level await.

  Run `tsc --noEmit plain.ts` and capture the error.
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/tla
hints:
  - 'Do not add `export {}` — the point is that a script is rejected.'
  - 'The error code is `TS1375`.'
  - 'Capture the compiler output.'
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
