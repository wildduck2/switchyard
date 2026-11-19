---
id: the-lib-option
title: "The lib option"
summary: "The `lib` option names the ambient library, the set of built-in types that the compiler assumes the runtime provides, from `Array.prototype.findLast` to `document`. This lesson shows the default library in TypeScript 7, which is the DOM plus ECMAScript through ES2025, and what breaks when you drop the DOM. It then shows how `--lib esnext` brings in the newest APIs, how `target` implies a default `lib` that `lib` can override, and the `TS5108` error you now get because `target: ES5` has been removed."
minutes: 27
objectives:
  - "Explain what the `lib` option controls and what the default includes"
  - "Predict the `TS2584` you get when the DOM is not in `lib`"
  - "Add the newest APIs with `--lib esnext`"
  - "Explain how `target` implies a default `lib`, and override it with `lib`"
  - "Recognize `TS5108` as the error for `target: ES5`, which TypeScript 7 removed"
sources:
  - title: "TSConfig Reference: lib"
    url: https://www.typescriptlang.org/tsconfig/#lib
  - title: "TSConfig Reference: target"
    url: https://www.typescriptlang.org/tsconfig/#target
  - title: "MDN: Array.prototype.findLast"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/findLast
resources:
  - title: "TSConfig Reference"
    url: https://www.typescriptlang.org/tsconfig
    kind: docs
    note: "The full list of options. `lib` and `target` sit together because one implies a default for the other. [[tsconfig-in-depth]] tours the file in depth."
  - title: "MDN: Array.fromAsync"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/fromAsync
    kind: reference
    note: "An API that the compiler types under `esnext` instead of a numbered edition, so it needs an explicit `lib` entry to type-check."
---

## What the library is

TypeScript ships a set of `.d.ts` files that describe the JavaScript runtime itself. They say that `Array` has a `map` method, that a `string` has `.length`, and that `document` and `fetch` exist. This is the *ambient library*, and the `lib` option names which parts of it your program gets. It has nothing to do with the code that you write. It is the compiler's model of what the environment already provides. Pick the wrong set, and a method that exists at runtime becomes an error, because the compiler was never told about it.

Run with no options, and you get a default library. In TypeScript 7, that default is the DOM plus modern ECMAScript. A browser global and an array method from ES2023 both type-check with nothing configured:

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

Both print nothing and exit with status 0. `document` comes from the DOM library, and `Array.prototype.findLast` comes from ES2023. The default `lib` includes the DOM and every ECMAScript edition through ES2025, so both are present without a flag.

## Set lib and you replace the default

When you pass `lib` explicitly, you replace the default instead of adding to it. You get exactly what you list and nothing else. Ask for `es2023` alone, and the DOM is gone:

```console runnable
$ tsc --noEmit --lib es2023 page.ts
page.ts(1,12): error TS2584: Cannot find name 'document'. Do you need to change your target library? Try changing the 'lib' compiler option to include 'dom'.
page.ts(2,1): error TS2584: Cannot find name 'console'. Do you need to change your target library? Try changing the 'lib' compiler option to include 'dom'.
```

`TS2584` is the error for a global that exists but is not in your `lib`, and it names the fix, which is to add `dom`. The first error points at `document` at `(1,12)`. The second line shows that `console`, at `(2,1)`, is gone too. `console` is not an ECMAScript built-in. It lives in the DOM library, and in a Node project it also comes from `@types/node`. Drop `dom` without a replacement, and you lose `console`, `fetch`, `document` and the rest of the browser globals at once. When you set `lib` by hand, list everything that you depend on, because the default no longer applies.

```quiz
id: lib-replaces-default
question: "You compile with `--lib es2023` and suddenly `document` and `console` are both `TS2584`. Why?"
options:
  - text: "`lib` replaces the default set instead of adding to it, and `document` and `console` come from the `dom` library, not from `es2023`"
    correct: true
  - "`es2023` is too old, because `document` arrived in a later edition"
  - "`console` was removed, because TypeScript 7 dropped it from the language"
  - "`--target es2023` is missing, because `lib` needs a matching target"
explain: "Setting `lib` replaces the default entirely, so you get only what you list. `document` and `console` live in the `dom` library, which `es2023` does not include. Add `dom` to the list to get them back."
```

## esnext for the newest proposals

Each finished ECMAScript edition has a numbered library, such as `es2022`, `es2023`, `es2024` and `es2025`. APIs that are newer than the last edition that the compiler numbers are gathered under `esnext`, which grows as the language does. The default stops at ES2025, so a newer API is not there until you ask for it. `Array.fromAsync` is one:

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

`TS2550` is the version of `TS2584` for properties and methods. The property exists in a newer library than the one you have, and the message names it, `'esnext' or later`. The position `(1,20)` points at `fromAsync`. Add `esnext` along with `dom`, so that you keep the browser globals, and the file type-checks:

```console runnable
$ tsc --noEmit --lib esnext,dom newest.ts

$ echo "exit $?"
exit 0
```

Choosing `esnext` is deliberate. You tell the compiler to trust APIs that may not be in every runtime yet, so your runtime must have them. For code that must run in many places, stay with a numbered `lib`. For a recent runtime that you control, `esnext` lets you use what it ships.

## target implies a lib, and lib overrides it

`target` controls the JavaScript version that the compiler emits, which is how new the syntax in the output may be. It also has a side effect. If you set `target` and do not set `lib`, the `target` picks a default `lib` to match. Set an old target, and you ask for an old library without saying so, so a modern method disappears even though you never touched `lib`:

```console runnable
$ tsc --noEmit --target es2017 recent.ts
recent.ts(2,19): error TS2550: Property 'findLast' does not exist on type 'number[]'. Do you need to change your target library? Try changing the 'lib' compiler option to 'es2023' or later.
recent.ts(2,29): error TS7006: Parameter 'n' implicitly has an 'any' type.
```

`--target es2017` brought in the ES2017 library and the DOM as its default, so `findLast`, from ES2023, is gone at `(2,19)`. With no type for the method, its callback parameter `n` at `(2,29)` gets no type from context, and the implicit `any` check reports it too. An explicit `lib` always wins over the default that `target` implies. Keep the old emit target, ask for the newer library explicitly, and the errors clear:

```console runnable
$ tsc --noEmit --target es2017 --lib es2023,dom recent.ts

$ echo "exit $?"
exit 0
```

That split is the useful part. `target` answers what syntax the output may use, and `lib` answers what the runtime provides. Some code needs a conservative `target` while it still runs on a runtime with the newest APIs, for example when a polyfill supplies the APIs. Then you lower `target` and raise `lib` separately.

```quiz
id: lib-target-split
question: "What is the difference between `target` and `lib`?"
options:
  - text: "`target` sets the JavaScript version that the compiler emits, and `lib` sets the built-in types that it assumes, overriding the default that `target` implies"
    correct: true
  - "They are the same setting, because both name an ECMAScript edition"
  - "`lib` sets the output version and `target` sets the available types, because `lib` names the edition to emit"
  - "Each matters only when the other is unset, because the two never apply together"
explain: "`target` controls the emitted syntax and, when `lib` is unset, picks a matching default library. `lib` controls the ambient types directly and takes precedence, so you can emit older syntax while you type against a newer runtime."
```

## target: ES5 is gone

For years, TypeScript defaulted `target` to ES3 and later ES5, so the output ran on old engines. TypeScript 7 removes ES5 as a target. Ask for it, and the compiler refuses before it does anything else:

```console runnable
$ tsc --noEmit --target es5 page.ts
error TS5108: Option 'target=ES5' has been removed. Please remove it from your configuration.
```

`TS5108` is a configuration error, not a type error. It has no file or line, because the compiler rejected the option itself. The compiler now assumes a runtime with classes, `let`, arrow functions and the rest of ES2015 and later built in, so it no longer rewrites code down to ES5. If you inherit an old `tsconfig.json` with `"target": "es5"`, you will see this error. The fix is the one that the message gives. Remove the setting, and let the modern default stand.

```mistakes
- **Setting `lib` and forgetting that it replaces the default.** `"lib": ["es2023"]` drops `dom` without a warning, so `console` and `fetch` disappear. List every library that you rely on, usually including `dom` for the browser globals.
- **Confusing `target` with `lib`.** Lowering `target` to run on an old engine also lowers the implied `lib`, which hides modern methods. Set `lib` explicitly when you want new types with old output.
- **Reaching for `esnext` by habit.** It types APIs that not every runtime has yet. Use a numbered `lib` unless you need one of those APIs and control the runtime.
- **Carrying `target: es5` forward.** TypeScript 7 removed it, and it reports `TS5108`. Delete the line, because the default target already emits modern syntax for modern runtimes.
```

## Practice

```task
id: lib-browser-esnext
title: Configure lib for a browser and esnext file
goal: |
  Work in `~/lab/ambient-and-global-types/lib-task`. The setup writes a `widget.ts` that uses both `document`, a DOM global, and `Array.fromAsync`, an `esnext` API. Write a `tsconfig.json` whose `lib` includes both `esnext` and `dom`, with `noEmit` on and `files` set to `["widget.ts"]`.

  One check runs `tsc` with no arguments, so that it reads the config, and it must report no errors. Another looks for `esnext` in `tsconfig.json`.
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
  - 'The DOM global `document` needs `dom`, and `Array.fromAsync` needs `esnext`, so list both.'
  - 'Run `tsc` with no file arguments so that it reads the `tsconfig.json`.'
  - 'The config has the shape `{ "compilerOptions": { "noEmit": true, "lib": ["esnext", "dom"] }, "files": ["widget.ts"] }`.'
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
  Work in `~/lab/ambient-and-global-types/lib-task`. The setup writes an `analytics.ts` that uses `Array.prototype.findLast`, and a second config, `narrow.json`, that sets `"lib": ["es2017", "dom"]`. That library is too old, so `tsc -p narrow.json` reports `TS2550`. Edit `narrow.json` so that its `lib` includes an edition new enough for `findLast`, ES2023 or later, and keeps `dom`.

  One check runs `tsc -p narrow.json`, which must report no errors. Another confirms that `analytics.ts` still calls `findLast`.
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
  - '`findLast` arrived in ES2023, so `es2017` is too old.'
  - 'Change the `lib` entry to `es2023` or newer, and keep `dom`.'
  - 'Compile with the named config, as in `tsc -p narrow.json`.'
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
