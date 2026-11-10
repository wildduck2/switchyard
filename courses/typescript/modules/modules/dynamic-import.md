---
id: dynamic-import
title: "Dynamic import"
summary: "A static `import` at the top of a file loads its target the moment the program starts; a dynamic `import(\"./mod\")` is an expression you call anywhere, which loads the module on demand and hands back a promise for its namespace. This lesson awaits a dynamic import to use a module's exports, reads the `Promise<typeof import(...)>` type the compiler infers, proves that the module's code runs only when the import is reached, and reaches a default export through the namespace's `.default`."
minutes: 25
objectives:
  - "Load a module on demand with the `import(\"./path\")` expression"
  - "Await the promise to reach the module's namespace and its exports"
  - "Read the `Promise<typeof import(...)>` type the compiler gives a dynamic import"
  - "Show that a dynamic import's module loads only when the call runs"
  - "Reach a default export through the namespace's `.default` property"
sources:
  - title: "MDN: import() — dynamic import"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/import
  - title: "TypeScript 2.4 release notes: Dynamic import expressions"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-4.html#dynamic-import-expressions
  - title: "MDN: await — top-level await"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/await
resources:
  - title: "MDN: JavaScript modules"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Modules
    kind: docs
    note: "The dynamic-import section shows the same `import()` expression at runtime, and why it returns a promise — the module may have to be fetched before it is ready."
  - title: "TypeScript Handbook: Modules Reference"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html
    kind: reference
    note: "The reference for how TypeScript types `import()` and how the `module` setting decides what it compiles to. Useful once you tune module output in the configuration part."
---

## Loading on demand

Every `import` so far has been **static**: written at the top of a file, resolved before the program runs, loaded whether or not the code path that uses it is ever reached. That is the right default — but sometimes you want to load a module *only if and when* you need it: an optional feature, a large library used on one rare path, a plugin chosen at runtime. For that TypeScript has the **dynamic import**, which looks like calling a function named `import`:

```console runnable
$ mkdir -p ~/lab/modules/dynamic

$ cd ~/lab/modules/dynamic

$ cat > mathd.ts <<'EOF'
export function add(a: number, b: number): number {
  return a + b
}

export const LABEL = "math"
EOF

$ cat > main.ts <<'EOF'
const m = await import("./mathd")
console.log(m.add(2, 3))
console.log(m.LABEL)
EOF

$ tsx main.ts
5
math
```

`import("./mathd")` is an expression, not a statement. It returns a **promise** that resolves to the module's namespace — the same object you would get from `import * as m`. Awaiting it gives `m`, and every export hangs off it: `m.add`, `m.LABEL`. Because it is an ordinary expression, you can write it inside an `if`, a function, a loop — anywhere a value is allowed, which is exactly what a static `import` cannot do. (The `await` at the top level works because this file is a module; top-level `await` is a module-only feature.)

## The promised type

The compiler knows precisely what the promise resolves to. Ask it, by letting a declaration file show the inferred type:

```console runnable
$ cat > holder.ts <<'EOF'
export const mod = import("./mathd")
EOF

$ tsc --declaration --emitDeclarationOnly holder.ts

$ cat holder.d.ts
export declare const mod: Promise<typeof import("./mathd")>;
```

`Promise<typeof import("./mathd")>` — a promise of the *type of the module namespace*. The `typeof import(...)` part is the compiler's name for "the shape of that module," so after you `await` it, `m.add` is fully typed, `m.nope` is a compile error, and you get the same checking a static import would give. A dynamic import trades nothing in type safety for its laziness.

```quiz
id: di-returns
question: "What does the expression `import(\"./mod\")` evaluate to?"
options:
  - text: "A promise that resolves to the module's namespace object"
    correct: true
  - "The module's namespace object directly"
  - "The module's default export"
  - "`void` — it only triggers loading"
explain: "A dynamic import returns a `Promise` for the namespace, because the module may need to be fetched or compiled first. You `await` it (or `.then()` it) to reach the exports, fully typed as `typeof import(...)`."
```

## It really is lazy

The promise is not the only difference. A dynamic import's module is loaded — and its top-level code runs — **only when the `import()` call is reached**, not at startup. Prove it with a module that announces itself, loaded behind a condition:

```console runnable
$ cat > heavy.ts <<'EOF'
console.log("heavy module loaded")

export function crunch(n: number): number {
  return n * n
}
EOF

$ cat > lazy.ts <<'EOF'
const want = process.argv.includes("--crunch")
console.log("program started")

if (want) {
  const h = await import("./heavy")
  console.log(h.crunch(9))
} else {
  console.log("skipped the heavy module")
}
EOF

$ tsx lazy.ts
program started
skipped the heavy module
```

No `--crunch` flag, so the `if` never ran, the `import("./heavy")` never executed, and `heavy.ts` **never loaded** — its `heavy module loaded` line is absent. Pass the flag and the module loads, right at the point the call runs:

```console runnable
$ tsx lazy.ts --crunch
program started
heavy module loaded
81
```

Notice the order: `program started` prints *before* `heavy module loaded`. The heavy module did not load at startup with the static imports — it loaded mid-run, the instant `await import("./heavy")` executed. That is the whole value of a dynamic import: work and memory you pay for only on the path that needs them. A static `import` of `heavy.ts` would have printed `heavy module loaded` first, every run, flag or no flag.

## Reaching a default export

The promise resolves to the namespace, so a **default** export is not the resolved value itself — it sits on the namespace under `.default`, exactly as it would after `import * as`:

```console runnable
$ cat > greeter.ts <<'EOF'
export default function greet(name: string): string {
  return `hi, ${name}`
}
EOF

$ cat > usedefault.ts <<'EOF'
const mod = await import("./greeter")
console.log(mod.default("Ada"))
EOF

$ tsx usedefault.ts
hi, Ada
```

`mod.default` is the greeter function. A common shorthand pulls it out on the spot: `const { default: greet } = await import("./greeter")`, renaming `default` to a usable name as you destructure. Either way, remember the resolved object is the *namespace* — the default lives on it, it is not the whole of it.

```quiz
id: di-lazy
question: "When does the module in `await import(\"./feature\")` load and run its top-level code?"
options:
  - text: "When the `import()` call is reached at runtime — not at program startup"
    correct: true
  - "At startup, like every import"
  - "Never; dynamic imports are erased"
  - "Only if the module has a default export"
explain: "A dynamic import loads on demand, at the point the expression runs. That is why it is used for optional or expensive modules: code on an untaken path is never loaded."
```

```mistakes
- **Forgetting to await the promise.** `const m = import("./x"); m.add(...)` reads `add` off a `Promise`, not the module — a type error, and `undefined` at runtime. `await` (or `.then`) first.
- **Expecting the default to be the resolved value.** `await import("./x")` gives the namespace; the default export is `.default` on it, not the result itself.
- **Reaching for a dynamic import everywhere.** It exists for on-demand loading. For a module you always need, a static `import` is simpler, loads once up front, and is easier to analyze.
- **Assuming the path can be any runtime string without care.** A bundler needs to see enough of the specifier to know what to prepare; a fully dynamic `import(userInput)` can defeat it. Keep the literal part of the path visible when you can.
```

## Practice

```task
id: di-load-on-demand
title: Load a formatter only when asked
goal: |
  Work in `~/lab/modules/ondemand`. Write `shout.ts` exporting `shout(s: string): string` that returns the string uppercased with a `"!"` appended. Then `cli.ts` that reads `process.argv.includes("--loud")`; when the flag is present it dynamically imports `shout` and prints `shout("hello")`, otherwise it prints `hello` unchanged.

  Run it both ways. Without the flag:

  ```
  hello
  ```

  With `--loud`:

  ```
  HELLO!
  ```
setup: |
  mkdir -p /home/learner/lab/modules/ondemand
  printf '{"type":"module"}\n' > /home/learner/lab/modules/ondemand/package.json
hints:
  - 'Uppercase with `s.toUpperCase()` and add `"!"`.'
  - 'Guard the dynamic import: `if (loud) { const m = await import("./shout"); ... }`.'
  - 'Top-level `await` works because the file is a module.'
checks:
  - name: Without the flag it prints the plain string
    run: cd /home/learner/lab/modules/ondemand && tsx cli.ts
    expect: 'hello'
  - name: With --loud it dynamically loads and shouts
    run: cd /home/learner/lab/modules/ondemand && tsx cli.ts --loud
    expect: 'HELLO!'
solution: |
  cd ~/lab/modules/ondemand
  cat > shout.ts <<'EOF'
  export function shout(s: string): string {
    return s.toUpperCase() + "!"
  }
  EOF
  cat > cli.ts <<'EOF'
  const loud = process.argv.includes("--loud")
  if (loud) {
    const m = await import("./shout")
    console.log(m.shout("hello"))
  } else {
    console.log("hello")
  }
  EOF
  tsx cli.ts
  tsx cli.ts --loud
```

```task
id: di-default-through-namespace
title: Call a default export from a dynamic import
goal: |
  Work in `~/lab/modules/dyndefault`. Write `stamp.ts` with a **default** export — a function `stamp(text: string): string` returning `"[" + text + "]"`. Then `run.ts` that dynamically imports it, reaches the default through the namespace, and prints:

  ```
  [done]
  ```
setup: |
  mkdir -p /home/learner/lab/modules/dyndefault
  printf '{"type":"module"}\n' > /home/learner/lab/modules/dyndefault/package.json
hints:
  - 'Mark it `export default function stamp(...)`.'
  - 'After `const mod = await import("./stamp")`, the function is `mod.default`.'
  - 'Or destructure: `const { default: stamp } = await import("./stamp")`.'
checks:
  - name: It calls the default export from the dynamic import
    run: cd /home/learner/lab/modules/dyndefault && tsx run.ts
    expect: '[done]'
  - name: It reaches the default through the namespace
    run: cd /home/learner/lab/modules/dyndefault && grep -qE 'await import\("\./stamp"\)' run.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/modules/dyndefault
  cat > stamp.ts <<'EOF'
  export default function stamp(text: string): string {
    return "[" + text + "]"
  }
  EOF
  cat > run.ts <<'EOF'
  const mod = await import("./stamp")
  console.log(mod.default("done"))
  EOF
  tsx run.ts
```
