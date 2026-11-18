---
id: dynamic-import
title: "Dynamic import"
summary: "A static `import` loads its target before the program runs. A dynamic `import(\"./mod\")` is an expression you can call anywhere, and it loads the module on demand and returns a promise for its namespace. This lesson awaits a dynamic import to use a module's exports, reads the `Promise<typeof import(...)>` type the compiler infers and shows that the module's code runs only when the call is reached. It also reaches a default export through the namespace's `.default`."
minutes: 25
objectives:
  - "Load a module on demand with the `import(\"./path\")` expression"
  - "Await the promise to reach the module's namespace and its exports"
  - "Read the `Promise<typeof import(...)>` type the compiler gives a dynamic import"
  - "Show that a dynamic import's module loads only when the call runs"
  - "Reach a default export through the namespace's `.default` property"
sources:
  - title: "MDN: import() (dynamic import)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/import
  - title: "TypeScript 2.4 release notes: Dynamic import expressions"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-4.html#dynamic-import-expressions
  - title: "MDN: await (top-level await)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/await
resources:
  - title: "MDN: JavaScript modules"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Modules
    kind: docs
    note: "Its dynamic-import section shows the same `import()` expression at runtime and explains why it returns a promise, since the module may have to be fetched before it is ready."
  - title: "TypeScript Handbook: Modules Reference"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html
    kind: reference
    note: "The reference for how TypeScript types `import()` and how the `module` setting decides what it compiles to. It becomes useful once you tune module output in the configuration part of the course."
---

## Loading on demand

Every `import` so far has been *static*. It sits at the top of a file, is resolved before the program runs and loads whether or not the code that uses it is ever reached. That is the right default, but sometimes you want a module only when you need it, such as an optional feature, a large library used on one rare path or a plugin chosen at runtime. For that, JavaScript has the *dynamic import*, which looks like a call to a function named `import`. The example awaits it at the top level, which needs an ES module, so the folder starts with a `package.json` that says so:

```console runnable
$ mkdir -p ~/lab/modules/dynamic

$ cd ~/lab/modules/dynamic

$ echo '{ "type": "module" }' > package.json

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

`import("./mathd")` is an expression, and a static `import` is a statement. The expression returns a promise that resolves to the module's namespace, the same object you would get from `import * as m`. Awaiting it gives `m`, and every export is a property on it, as in `m.add` and `m.LABEL`. Because it is an ordinary expression, you can write it inside an `if`, a function or a loop, anywhere a value is allowed, which a static `import` cannot do.

The `await` sits at the top level of the file, outside any function, and top-level `await` works only in an ES module. `tsx` decides that from the nearest `package.json`. Without `"type": "module"`, it compiles the file to CommonJS and stops with `Top-level await is currently not supported with the "cjs" output format`. That is what would happen anywhere else under `~/lab`, whose `package.json` has no `"type"` field. `tsc` has a rule of its own. A file with no top-level `import` or `export` is a script to it, so `tsc --noEmit main.ts` rejects the `await` with `TS1375`. The module-vs-script lesson covers that rule and its one-line fix.

## The promised type

The compiler knows what the promise resolves to, and a declaration file shows the inferred type:

```console runnable
$ cat > holder.ts <<'EOF'
export const mod = import("./mathd")
EOF

$ tsc --declaration --emitDeclarationOnly holder.ts

$ cat holder.d.ts
export declare const mod: Promise<typeof import("./mathd")>;
```

The type is `Promise<typeof import("./mathd")>`, a promise of the module namespace's type. `typeof import(...)` is the compiler's name for the shape of that module, so after you `await` it, `m.add` is fully typed and `m.nope` is a compile error (`TS2339`). You get the same checking a static import gives. That holds only while the path is a string literal written in the call. With the path in a variable, even a `const`, the compiler does not resolve it, and the result is `Promise<any>`.

```quiz
id: di-returns
question: "What does the expression `import(\"./mod\")` evaluate to?"
options:
  - text: "A promise that resolves to the module's namespace object"
    correct: true
  - "The module's namespace object itself"
  - "The module's default export"
  - "`void`, because it only starts the loading"
explain: "A dynamic import returns a `Promise` for the namespace, because the module may need to be fetched or compiled first. You `await` it, or call `.then()` on it, to reach the exports, which are typed as `typeof import(...)`."
```

## Loading happens at the call

The promise is not the only difference. A dynamic import loads its module, and runs the module's top-level code, only when the `import()` call is reached. To see it, load a module that announces itself from behind a condition:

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

There was no `--crunch` flag, so the `if` branch never ran, the `import("./heavy")` never executed and `heavy.ts` never loaded. Its `heavy module loaded` line is missing. Pass the flag and the module loads at the point the call runs:

```console runnable
$ tsx lazy.ts --crunch
program started
heavy module loaded
81
```

`program started` prints before `heavy module loaded`. The heavy module did not load at startup. It loaded mid-run, when `await import("./heavy")` executed. That is what a dynamic import is for, since you pay the work and memory of a module only on the path that needs it. A static `import` of `heavy.ts` would have printed `heavy module loaded` first on every run, with or without the flag.

## Reaching a default export

The promise resolves to the namespace, so a default export is not the resolved value itself. It sits on the namespace under `.default`, as it would after `import * as`:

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

`mod.default` is the greeter function. A common shorthand pulls it out on the spot, as in `const { default: greet } = await import("./greeter")`, which renames `default` to a usable name as you destructure. Either way, the resolved object is the namespace, and the default export is one property on it.

```quiz
id: di-lazy
question: "When does the module in `await import(\"./feature\")` load and run its top-level code?"
options:
  - text: "When the `import()` call is reached at runtime, not at program startup"
    correct: true
  - "At startup, like a static import"
  - "Never, because dynamic imports are erased"
  - "Only if the module has a default export"
explain: "A dynamic import loads on demand, at the point the expression runs. That is why it is used for optional or expensive modules, since code on a path that never runs is never loaded."
```

```mistakes
- **Forgetting to await the promise.** `const m = import("./x")` followed by `m.add(...)` reads `add` off a `Promise`. `tsc` reports `TS2339`, and at runtime `m.add` is `undefined`. Await the promise, or call `.then` on it, first.
- **Expecting the default to be the resolved value.** `await import("./x")` gives the namespace, and the default export is its `.default` property.
- **Using a dynamic import everywhere.** It exists for on-demand loading. For a module you always need, a static `import` is simpler, loads once up front and is easier for tools to analyze.
- **Building the path from a runtime string.** With a path that is not a string literal, `tsc` types the result as `Promise<any>` and checks nothing. A bundler also needs to see enough of the path to know which files to include, and a fully dynamic `import(userInput)` can defeat it. Keep the path a literal when you can.
```

## Practice

```task
id: di-load-on-demand
title: Load a formatter only when asked
goal: |
  Work in `~/lab/modules/ondemand`, where the setup has already written a `package.json` with `"type": "module"`. Write `shout.ts`, which exports `shout(s: string): string` and returns the string uppercased with a `"!"` appended. Then write `cli.ts`, which checks `process.argv.includes("--loud")`. When the flag is present, it dynamically imports `shout` and prints `shout("hello")`. Otherwise it prints `hello` unchanged.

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
  - 'Top-level `await` works here because the `package.json` in this folder makes the file an ES module.'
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
  Work in `~/lab/modules/dyndefault`. Write `stamp.ts` with a default export, a function `stamp(text: string): string` that returns `"[" + text + "]"`. Then write `run.ts`, which dynamically imports it, reaches the default through the namespace and prints:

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
