---
id: the-lib-option
title: "The lib option"
summary: "The `lib` option names the ambient library — the set of built-in types the compiler assumes the runtime provides, from `Array.prototype.findLast` to `document`. This lesson shows the default library TypeScript 7 gives you (the DOM plus ECMAScript through ES2025), what breaks when you drop the DOM, how `--lib esnext` pulls in the newest proposals, how `target` implies a default `lib` that `lib` can override, and the `TS5108` you now get because `target: ES5` has been removed from the language entirely."
minutes: 27
objectives:
  - "Explain what the `lib` option controls and what the default includes"
  - "Predict the `TS2584` you get when the DOM is not in `lib`"
  - "Add the newest APIs with `--lib esnext`"
  - "Explain how `target` implies a default `lib`, and override it with `lib`"
  - "Recognize `TS5108`: `target: ES5` has been removed in TypeScript 7"
sources:
  - title: "TypeScript tsconfig reference: lib"
    url: https://www.typescriptlang.org/tsconfig/#lib
  - title: "TypeScript tsconfig reference: target"
    url: https://www.typescriptlang.org/tsconfig/#target
  - title: "MDN: Array.prototype.findLast"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/findLast
resources:
  - title: "TypeScript Handbook: The TSConfig Reference"
    url: https://www.typescriptlang.org/tsconfig
    kind: docs
    note: "The full option list. `lib` and `target` sit together because one implies a default for the other; the in-depth tour of the file is [[tsconfig-in-depth]]."
  - title: "MDN: Array.fromAsync"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/fromAsync
    kind: reference
    note: "An example of an API new enough to live under `esnext` rather than a numbered year, so it needs an explicit `lib` entry to type-check."
---

## What the library is

TypeScript ships a set of `.d.ts` files that describe the JavaScript runtime itself — that `Array` has a `map` method, that a `string` has `.length`, that `document` and `fetch` exist. This is the **ambient library**, and the `lib` option names which parts of it your program gets. It has nothing to do with the code you write; it is the compiler's model of what the environment already provides. Pick the wrong set and a perfectly real method becomes an error, because the compiler was never told it exists.

Run with no options and you get a default library. In TypeScript 7 that default is generous — the DOM plus modern ECMAScript. A browser global and a 2023-era array method both type-check with nothing configured:

```console runnable
$ mkdir -p ~/lab/ambient-and-global-types/lib

$ cd ~/lab/ambient-and-global-types/lib

$ cat > page.ts <<'EOF'
const el = document.getElementById("app")
console.log(el?.id)
EOF

$ tsc --noEmit page.ts

$ echo "exit $?"
exit 0
```

```console runnable
$ cat > recent.ts <<'EOF'
const nums = [1, 2, 3, 4]
const even = nums.findLast((n) => n % 2 === 0)
console.log(even)
EOF

$ tsc --noEmit recent.ts

$ echo "exit $?"
exit 0
```

Both are silent and exit zero. `document` comes from the **DOM** library, and `Array.prototype.findLast` from **ES2023**; the default `lib` includes the DOM and every ECMAScript version through ES2025, so both are present without a flag.

## Set lib and you replace the default

The moment you pass `lib` explicitly, you are not adding to the default — you are **replacing** it. You get exactly what you list and nothing else. Ask for `es2023` alone and the DOM is gone:

```console runnable
$ tsc --noEmit --lib es2023 page.ts
page.ts(1,12): error TS2584: Cannot find name 'document'. Do you need to change your target library? Try changing the 'lib' compiler option to include 'dom'.
page.ts(2,1): error TS2584: Cannot find name 'console'. Do you need to change your target library? Try changing the 'lib' compiler option to include 'dom'.
```

`TS2584` is the "this global is real, but not in your `lib`" error, and it names the fix: add `dom`. Note the second line — `console` is gone too. `console` is not an ECMAScript built-in; it lives in the DOM library (and, in a Node project, in `@types/node`). Drop `dom` without replacing it and you lose `console`, `fetch`, `document`, and the rest of the browser surface in one move. The lesson: when you set `lib` by hand, list *everything* you depend on, because the default is no longer helping you.

```quiz
id: lib-replaces-default
question: "You compile with `--lib es2023` and suddenly `document` and `console` are both `TS2584`. Why?"
options:
  - text: "`lib` replaces the default set rather than adding to it, and neither `document` nor `console` is in `es2023` — they come from the `dom` library"
    correct: true
  - "`es2023` is too old to include `document`"
  - "`console` was removed from TypeScript 7"
  - "You also need to pass `--target es2023`"
explain: "Setting `lib` replaces the default entirely, so you get only what you list. `document` and `console` live in the `dom` library, which `es2023` does not include. Add `dom` to the list to get them back."
```

## esnext for the newest proposals

Each finished ECMAScript edition has a numbered library — `es2022`, `es2023`, `es2024`, `es2025`. Proposals that are implemented but not yet in a finished edition are gathered under **`esnext`**, which is a moving target that grows as the language does. Because the default stops at the current standard, a brand-new API is not there until you ask. `Array.fromAsync` is one:

```console runnable
$ cat > newest.ts <<'EOF'
const rows = Array.fromAsync(stream())

async function* stream() {
  yield "a"
  yield "b"
}

void rows
EOF

$ tsc --noEmit newest.ts
newest.ts(1,20): error TS2550: Property 'fromAsync' does not exist on type 'ArrayConstructor'. Do you need to change your target library? Try changing the 'lib' compiler option to 'esnext' or later.
```

`TS2550` is `TS2584`'s cousin for methods: the property is real in a newer library than the one you have. The message says exactly which — `'esnext' or later`. Add it, alongside `dom` so you keep the browser globals, and it type-checks:

```console runnable
$ tsc --noEmit --lib esnext,dom newest.ts

$ echo "exit $?"
exit 0
```

Reaching for `esnext` is a deliberate choice: you are telling the compiler to trust an API that the standard has not finalized, so your runtime had better have it. For code that must run broadly, stick to a numbered `lib`; for a cutting-edge runtime you control, `esnext` lets you use what it ships.

## target implies a lib, and lib overrides it

`target` controls the JavaScript *version the compiler emits* — how new the syntax in the output may be. It also carries a side effect: if you set `target` and do not set `lib`, the `target` picks a default `lib` to match. Set an old target and you implicitly ask for an old library, so a modern method disappears even though you never touched `lib`:

```console runnable
$ tsc --noEmit --target es2017 recent.ts
recent.ts(2,19): error TS2550: Property 'findLast' does not exist on type 'number[]'. Do you need to change your target library? Try changing the 'lib' compiler option to 'es2023' or later.
recent.ts(2,29): error TS7006: Parameter 'n' implicitly has an 'any' type.
```

`--target es2017` pulled in the ES2017 library as its default, so `findLast` (ES2023) is gone — and with no type for the method, its callback parameter `n` has no contextual type and trips the implicit-`any` check too. The two options are independent, though: `lib` always wins over the `target`'s implied default. Keep the old emit target but ask for the newer library explicitly, and the error clears:

```console runnable
$ tsc --noEmit --target es2017 --lib es2023,dom recent.ts

$ echo "exit $?"
exit 0
```

That split is the useful part. `target` answers "what syntax may the output use?"; `lib` answers "what does the runtime provide?". A transpiler or an older engine might need a conservative `target` while still running on a runtime that has the newest APIs — so you lower `target` and raise `lib` separately.

```quiz
id: lib-target-split
question: "What is the difference between `target` and `lib`?"
options:
  - text: "`target` sets the JavaScript version the compiler emits; `lib` sets which built-in types the compiler assumes exist — and `lib` overrides the default that `target` implies"
    correct: true
  - "They are two names for the same setting"
  - "`lib` sets the output version and `target` sets the available types"
  - "`target` only matters when `lib` is unset, and vice versa"
explain: "`target` controls emitted syntax and, when `lib` is unset, picks a matching default library. `lib` controls the ambient types directly and takes precedence, so you can emit older syntax while still typing against a newer runtime."
```

## target: ES5 is gone

For most of TypeScript's history the default `target` was `ES5`, so output ran on very old engines. TypeScript 7 drops that floor: `ES5` has been removed as a target entirely. Ask for it and the compiler refuses before it does anything else:

```console runnable
$ tsc --noEmit --target es5 page.ts
error TS5108: Option 'target=ES5' has been removed. Please remove it from your configuration.
```

`TS5108` is a configuration error, not a type error — there is no file or line, because the compiler rejected the option itself. The modern language assumes a runtime with classes, `let`, arrow functions, and the rest of ES2015+ built in, so downleveling all the way to ES5 is no longer supported. If you inherit an old `tsconfig.json` with `"target": "es5"`, this is the error you will see, and the fix is the one the message gives: remove it and let the modern default stand.

```mistakes
- **Setting `lib` and forgetting it replaces the default.** `"lib": ["es2023"]` silently drops `dom`, so `console` and `fetch` vanish. List every library you rely on, usually including `dom` for the browser globals.
- **Confusing `target` with `lib`.** Lowering `target` to run on an old engine also lowers the implied `lib`, hiding modern methods. Set `lib` explicitly when you want new types with old emit.
- **Reaching for `esnext` by habit.** It types APIs the standard has not finalized. Use a numbered `lib` unless you specifically need a proposal and control the runtime.
- **Carrying `target: es5` forward.** TypeScript 7 removed it (`TS5108`). Delete the line; the default target already emits modern syntax for modern runtimes.
```

## Practice

```task
id: lib-browser-esnext
title: Configure lib for a browser and esnext file
goal: |
  Work in `~/lab/ambient-and-global-types/lib-task`. A `widget.ts` is present that uses both `document` (a DOM global) and `Array.fromAsync` (an `esnext` API). Write a `tsconfig.json` whose `lib` includes both `esnext` and `dom`, with `noEmit` on and `files` set to `["widget.ts"]`, so `tsc` type-checks it cleanly.

  Running `tsc` (which reads the config) should be silent; a follow-up check prints:

  ```
  clean
  ```
folder: /home/learner/lab/ambient-and-global-types/lib-task
setup: |
  mkdir -p /home/learner/lab/ambient-and-global-types/lib-task
  cat > /home/learner/lab/ambient-and-global-types/lib-task/widget.ts <<'EOF'
  const root = document.getElementById("root")
  const items = Array.fromAsync(source())

  async function* source() {
    yield 1
    yield 2
  }

  void root
  void items
  EOF
hints:
  - 'The DOM global `document` needs `dom`; `Array.fromAsync` needs `esnext`. List both.'
  - 'Run `tsc` with no file arguments so it reads the `tsconfig.json`.'
  - 'Shape: `{ "compilerOptions": { "noEmit": true, "lib": ["esnext", "dom"] }, "files": ["widget.ts"] }`.'
checks:
  - name: The config type-checks the file cleanly
    run: cd /home/learner/lab/ambient-and-global-types/lib-task && tsc && echo clean
    expect: clean
  - name: The lib includes esnext
    run: 'cd /home/learner/lab/ambient-and-global-types/lib-task && grep -q ''esnext'' tsconfig.json && echo found'
    expect: found
solution: |
  cd ~/lab/ambient-and-global-types/lib-task
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "noEmit": true,
      "lib": ["esnext", "dom"]
    },
    "files": ["widget.ts"]
  }
  EOF
  tsc && echo clean
```

```task
id: lib-fix-the-lib
title: Raise the lib so a modern method resolves
goal: |
  Still in `~/lab/ambient-and-global-types/lib-task`, an `analytics.ts` uses `Array.prototype.findLast`, and a second config `narrow.json` sets `"lib": ["es2017", "dom"]`, which is too old — compiling with it reports `TS2550`. Edit `narrow.json` so the `lib` includes a version new enough for `findLast` (ES2023 or later), keeping `dom`, so it type-checks.

  Compiling with the fixed config should print:

  ```
  clean
  ```
folder: /home/learner/lab/ambient-and-global-types/lib-task
setup: |
  mkdir -p /home/learner/lab/ambient-and-global-types/lib-task
  cat > /home/learner/lab/ambient-and-global-types/lib-task/analytics.ts <<'EOF'
  const scores = [10, 20, 30]
  const last = scores.findLast((n) => n > 15)
  console.log(last)
  EOF
  cat > /home/learner/lab/ambient-and-global-types/lib-task/narrow.json <<'EOF'
  {
    "compilerOptions": {
      "noEmit": true,
      "lib": ["es2017", "dom"]
    },
    "files": ["analytics.ts"]
  }
  EOF
hints:
  - '`findLast` arrived in ES2023; `es2017` is too old.'
  - 'Change the `lib` entry to `es2023` (or newer) and keep `dom`.'
  - 'Compile with the named config: `tsc -p narrow.json`.'
checks:
  - name: The fixed config type-checks cleanly
    run: cd /home/learner/lab/ambient-and-global-types/lib-task && tsc -p narrow.json && echo clean
    expect: clean
  - name: The file still calls findLast
    run: 'cd /home/learner/lab/ambient-and-global-types/lib-task && grep -q ''findLast'' analytics.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/ambient-and-global-types/lib-task
  cat > narrow.json <<'EOF'
  {
    "compilerOptions": {
      "noEmit": true,
      "lib": ["es2023", "dom"]
    },
    "files": ["analytics.ts"]
  }
  EOF
  tsc -p narrow.json && echo clean
```
