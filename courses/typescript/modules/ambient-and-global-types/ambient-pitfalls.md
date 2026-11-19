---
id: ambient-pitfalls
title: "Ambient pitfalls"
summary: "Ambient and global declarations reach the whole program, so their mistakes reach it too. A file that you thought was private leaks its names into the global scope, two global declarations clash, or a declared global never gets a runtime value and crashes. This lesson reproduces each one. You see the `TS2451` error from a leaked `const`, the `TS2403` error from two declarations that disagree, the clash with a built-in global and the clean compile that throws `ReferenceError` at runtime, and the small habits that prevent them."
minutes: 25
objectives:
  - "Explain how a script file leaks its top-level names into the global scope"
  - "Fix a leak by making the file a module"
  - "Recognize `TS2451` and `TS2403` from clashing declarations"
  - "Avoid naming globals after existing built-ins"
  - "Remember that a global declaration still needs a runtime value"
sources:
  - title: "TypeScript Modules Theory: Scripts and Modules in JavaScript"
    url: https://www.typescriptlang.org/docs/handbook/modules/theory.html#scripts-and-modules-in-javascript
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
  - title: "MDN: Window name"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Window/name
resources:
  - title: "TypeScript Modules Theory"
    url: https://www.typescriptlang.org/docs/handbook/modules/theory.html
    kind: docs
    note: "The rule behind leaked globals. A file with no import or export is a script, and its top-level names are global. [[modules]] covers the module system itself."
  - title: "TypeScript Handbook: Declaration Files Do's and Don'ts"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/do-s-and-don-ts.html
    kind: reference
    note: "Advice for writing ambient declarations that do not clash or mislead. [[declaration-merging-and-augmentation]] covers the merging behind these clashes."
---

## The accidental global

The rule from the first lesson cuts both ways. A file with no `import` and no `export` is a script, and the top-level declarations of a script live in the global scope. That is what you want for a deliberate ambient `.d.ts`, and it is what you do not want for an ordinary code file. Write two unrelated files that each declare a top-level `REGION`, forget to make them modules, and they clash in the global scope:

```console runnable
$ mkdir -p ~/lab/ambient-and-global-types/pitfalls

$ cd ~/lab/ambient-and-global-types/pitfalls

$ cat > metrics.ts <<'EOF'
const REGION = "us-east"
console.log(REGION)
EOF

$ cat > billing.ts <<'EOF'
const REGION = "eu-west"
console.log(REGION)
EOF

$ tsc --noEmit metrics.ts billing.ts
billing.ts(1,7): error TS2451: Cannot redeclare block-scoped variable 'REGION'.
metrics.ts(1,7): error TS2451: Cannot redeclare block-scoped variable 'REGION'.
```

Neither file mentions the other, yet `TS2451` says that `REGION` is declared twice. The compiler reports it once in each file, and `(1,7)` points at `REGION` after `const`. Both files are scripts, so both `REGION` constants are the same global, and you cannot declare a `const` twice. The surprise is that two files that you meant to be independent share one scope that you never asked for.

The fix is to make each file a module. Any `import` or `export` does it, and `export {}` is the smallest form. Once a file is a module, its top-level names are local to it, and the clash is gone:

```console runnable
$ cat > metrics.ts <<'EOF'
export {}

const REGION = "us-east"
console.log(REGION)
EOF

$ cat > billing.ts <<'EOF'
export {}

const REGION = "eu-west"
console.log(REGION)
EOF

$ tsc --noEmit metrics.ts billing.ts

$ echo "exit $?"
exit 0
```

This is why so many projects give every file at least one `import` or `export`. Many go further and turn on `moduleDetection: "force"`, which makes the compiler treat every file as a module. A module keeps its names to itself, and a script shares them with every other script.

```quiz
id: ap-leak
question: "Two unrelated files each declare `const CACHE = ...` at the top level, and the compiler reports `TS2451: Cannot redeclare`. Why, and what fixes it?"
options:
  - text: "Both files are scripts, so both constants are one global, and making each file a module with `export {}` keeps the names local"
    correct: true
  - "The two files import each other, because a cycle declares each name twice"
  - "`CACHE` is a reserved word, because the compiler keeps it for caching"
  - "`const` is not allowed at the top level, because only `var` is"
explain: "A file with no import or export is a script, and its top-level names are global, so two top-level `CACHE` constants clash. Adding an `import` or `export` turns each file into a module, which keeps its names to itself and ends the clash."
```

## Clashing declarations

Even when you mean to declare a global, two declarations can disagree. Declare the same ambient variable twice with different types, and the compiler refuses to pick one:

```console runnable
$ cat > settings.d.ts <<'EOF'
declare var CACHE_TTL: string
declare var CACHE_TTL: number
EOF

$ tsc --noEmit settings.d.ts
settings.d.ts(2,13): error TS2403: Subsequent variable declarations must have the same type.  Variable 'CACHE_TTL' must be of type 'string', but here has type 'number'.
```

`TS2403` is the error for a global that is declared twice with types that do not match. `(2,13)` points at `CACHE_TTL` in the second declaration, and the message names both types. It happens most often when two `.d.ts` files, such as one that you wrote and one from a dependency, describe the same global differently. The fix is to make them agree, or to stop declaring the global in one of the places.

A less obvious version is a clash with a global that the built-in library already declares. The DOM library declares a global `const name` of type `void`, marked as deprecated, so that code which uses the old `window.name` global by mistake gets an error. Declaring your own global `name` clashes with it:

```console
$ cat > shadow.ts <<'EOF'
declare const name: number
EOF

$ tsc --noEmit shadow.ts
.../lib/lib.dom.d.ts(43468,15): error TS2451: Cannot redeclare block-scoped variable 'name'.
shadow.ts(1,15): error TS2451: Cannot redeclare block-scoped variable 'name'.
```

The first line points into `lib.dom.d.ts`, where `name` is already declared. Its real path is a long relative path to the folder where the compiler is installed, shortened here to `...`. The second line points at your `name` at `(1,15)`. Your declaration is fighting the standard library. Built-in global names such as `name`, `origin`, `top`, `event`, `length` and `status` are easy to reach for, and each one is already taken. Give your globals distinctive names, such as `appName` instead of `name`, so that they never clash with the environment. A local `const name` inside a module is fine, because the module scope hides the global.

```quiz
id: ap-clash-builtin
question: "Why does `declare const name: number` raise an error on its own, with nothing else declaring `name`?"
options:
  - text: "The DOM library already declares a global `name`, so your declaration clashes with the built-in one"
    correct: true
  - "`name` is a reserved keyword, because the compiler uses it for function names"
  - "A `declare const` always needs an initializer, because a constant must have a value"
  - "`number` is not allowed for a global, because globals must be strings"
explain: "The ambient library already declares many globals, such as `name`, `origin`, `top` and `length`. Declaring your own global with one of those names clashes with the built-in declaration. A distinctive name avoids the clash entirely."
```

## A declaration is still only a promise

The last pitfall passes every type-check and then fails. A global declaration adds a type and no value, so if nothing provides the value at runtime, the compiler is satisfied and the program is not. Declare a global, use it and never set it:

```console runnable
$ cat > promise.ts <<'EOF'
export {}

declare global {
  var SESSION_ID: string
}

console.log(SESSION_ID.slice(0, 4))
EOF

$ tsc --noEmit promise.ts

$ echo "exit $?"
exit 0
```

`tsc` prints nothing and exits with status 0, because the compiler believes that `SESSION_ID` is a `string`. But nothing ever assigned it, so running the file throws. The stack trace on stderr includes this line:

```console runnable
$ tsx promise.ts
```
```text
ReferenceError: SESSION_ID is not defined
```

The declaration promised a value that no code delivered. [[declaration-files]] taught the same thing about the `declare` keyword. An ambient declaration describes the world and does not create anything. When you declare a global, make sure that something real provides it, such as a bundler, a script or an assignment. Otherwise the crash that the compiler did not catch happens at runtime.

```mistakes
- **Leaving ordinary files as scripts.** A code file with no import or export shares its top-level names globally and can clash with another file. Make every code file a module, and keep script files for deliberate ambient declarations.
- **Declaring the same global in two places.** Two `.d.ts` files that describe one global with different types give `TS2403`. Declare each global once, and make the declarations from dependencies and from your project agree.
- **Naming a global after a built-in.** `name`, `origin`, `top`, `length` and `event` are already globals. Declaring one again is a clash, and a distinctive name avoids it.
- **Declaring a global that you never provide.** The type-check passes, and the program throws `ReferenceError` at runtime. A declaration is a promise, so keep it with a real value.
```

## Practice

```task
id: ap-fix-leak
title: Stop two files leaking a global
goal: |
  Work in `~/lab/ambient-and-global-types/pitfalls-task`. The setup writes two scripts, `auth.ts` and `cart.ts`, that each declare a top-level `const STATE = ...`, so compiling them together fails with `TS2451`. Make each file a module by adding `export {}` at the top, so that their `STATE` constants are local.

  One check runs `tsc --noEmit auth.ts cart.ts`, which must report no errors. Another looks for `export {}` in both files.
folder: /home/learner/lab/ambient-and-global-types/pitfalls-task
setup: |
  mkdir -p /home/learner/lab/ambient-and-global-types/pitfalls-task
  cat > /home/learner/lab/ambient-and-global-types/pitfalls-task/auth.ts <<'EOF'
  const STATE = "signed-in"
  console.log(STATE)
  EOF
  cat > /home/learner/lab/ambient-and-global-types/pitfalls-task/cart.ts <<'EOF'
  const STATE = "checkout"
  console.log(STATE)
  EOF
hints:
  - 'The clash happens because both files are scripts, which share the global scope.'
  - 'Add `export {}` as the first line of each file to make it a module.'
  - 'Compile both together with `tsc --noEmit auth.ts cart.ts`.'
checks:
  - name: The two files type-check together
    run: cd /home/learner/lab/ambient-and-global-types/pitfalls-task && tsc --noEmit auth.ts cart.ts && echo clean
    expect: clean
  - name: Both files are now modules
    run: 'cd /home/learner/lab/ambient-and-global-types/pitfalls-task && grep -q ''export {}'' auth.ts && grep -q ''export {}'' cart.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/ambient-and-global-types/pitfalls-task
  cat > auth.ts <<'EOF'
  export {}

  const STATE = "signed-in"
  console.log(STATE)
  EOF
  cat > cart.ts <<'EOF'
  export {}

  const STATE = "checkout"
  console.log(STATE)
  EOF
  tsc --noEmit auth.ts cart.ts && echo clean
```

```task
id: ap-fix-clash
title: Reconcile a clashing declaration
goal: |
  Work in `~/lab/ambient-and-global-types/pitfalls-task`. The setup writes a `config.d.ts` that declares the global `MAX_CONNECTIONS` twice, once as `string` and once as `number`, which is `TS2403`. The value is a count, so fix the file so that it declares `MAX_CONNECTIONS` once as a `number`.

  One check runs `tsc --noEmit config.d.ts`, which must report no errors. Another looks for `MAX_CONNECTIONS: number` in `config.d.ts`.
folder: /home/learner/lab/ambient-and-global-types/pitfalls-task
setup: |
  mkdir -p /home/learner/lab/ambient-and-global-types/pitfalls-task
  cat > /home/learner/lab/ambient-and-global-types/pitfalls-task/config.d.ts <<'EOF'
  declare var MAX_CONNECTIONS: string
  declare var MAX_CONNECTIONS: number
  EOF
hints:
  - 'Two declarations of one global must have the same type, and here they disagree.'
  - 'Keep the `number` declaration and remove the `string` one.'
  - 'A single `declare var MAX_CONNECTIONS: number` type-checks cleanly.'
checks:
  - name: The declaration file type-checks
    run: cd /home/learner/lab/ambient-and-global-types/pitfalls-task && tsc --noEmit config.d.ts && echo clean
    expect: clean
  - name: MAX_CONNECTIONS is declared as a number
    run: 'cd /home/learner/lab/ambient-and-global-types/pitfalls-task && grep -qE ''MAX_CONNECTIONS: number'' config.d.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/ambient-and-global-types/pitfalls-task
  cat > config.d.ts <<'EOF'
  declare var MAX_CONNECTIONS: number
  EOF
  tsc --noEmit config.d.ts && echo clean
```
