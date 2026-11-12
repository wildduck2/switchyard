---
id: ambient-pitfalls
title: "Ambient pitfalls"
summary: "Ambient and global declarations reach the whole program, so their mistakes are program-wide: a file you thought was private leaks its names into the global scope, two global declarations clash, or a declared global is never given a runtime value and crashes. This lesson reproduces each one — the `TS2451` from a leaked `const`, the `TS2403` from two incompatible declarations, the collision with a built-in global, and the clean compile that throws `ReferenceError` at runtime — and shows the small habits that prevent them."
minutes: 25
objectives:
  - "Explain how a script file leaks its top-level names into the global scope"
  - "Fix a leak by making the file a module"
  - "Recognize `TS2451` and `TS2403` from clashing declarations"
  - "Avoid naming globals after existing built-ins"
  - "Remember that a global declaration still needs a runtime value"
sources:
  - title: "TypeScript Handbook: Modules — Scripts vs. modules"
    url: https://www.typescriptlang.org/docs/handbook/modules/theory.html#scripts-and-modules
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
  - title: "MDN: Window name"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Window/name
resources:
  - title: "TypeScript Handbook: Modules — Theory"
    url: https://www.typescriptlang.org/docs/handbook/modules/theory.html
    kind: docs
    note: "The script-versus-module rule at the root of leaked globals — a file with no import or export is a script, and its top-level names are global. The module system itself is [[modules]]."
  - title: "TypeScript Handbook: declaration files do's and don'ts"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/do-s-and-don-ts.html
    kind: reference
    note: "Guidance for writing ambient declarations that do not collide or mislead. The merging behind these clashes is detailed in [[declaration-merging-and-augmentation]]."
---

## The accidental global

The rule from the first lesson cuts both ways. A file with no `import` and no `export` is a script, and a script's top-level declarations live in the **global scope** — which is exactly what you want for a deliberate ambient `.d.ts`, and exactly what you do not want for an ordinary code file. Write two unrelated files that each happen to declare a top-level `REGION`, forget to make them modules, and they collide at the global scope:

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

Neither file mentions the other, yet `TS2451` says `REGION` is declared twice. Both files are scripts, so both `REGION` constants are the *same* global, and you cannot declare a `const` twice. The surprise is that two files you meant to be independent are sharing a namespace you never opted into.

The fix is to make each file a module. Any `import` or `export` does it; `export {}` is the minimal form. Once a file is a module, its top-level names are local to it, and the collision is gone:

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

This is why "every file should have at least one `import` or `export`" is such common advice, and why many projects turn on a lint rule to enforce it. A module keeps its names to itself; a script shares them with the world.

```quiz
id: ap-leak
question: "Two unrelated files each declare `const CACHE = ...` at the top level, and the compiler reports `TS2451: Cannot redeclare`. Why, and what fixes it?"
options:
  - text: "Both files are scripts, so both `CACHE` constants are the same global; making each file a module (e.g. with `export {}`) keeps the names local"
    correct: true
  - "The two files import each other in a cycle; break the cycle"
  - "`CACHE` is a reserved word; rename it"
  - "`const` cannot be used at the top level; use `var`"
explain: "A file with no import or export is a script, and its top-level names are global, so two top-level `CACHE` constants collide. Adding an `import` or `export` turns each file into a module, scoping its names to itself and ending the clash."
```

## Clashing declarations

Even when you mean to declare a global, two declarations can disagree. Declare the same ambient variable twice with incompatible types and the compiler refuses to pick one:

```console runnable
$ cat > settings.d.ts <<'EOF'
declare var CACHE_TTL: string
declare var CACHE_TTL: number
EOF

$ tsc --noEmit settings.d.ts
settings.d.ts(2,13): error TS2403: Subsequent variable declarations must have the same type.  Variable 'CACHE_TTL' must be of type 'string', but here has type 'number'.
```

`TS2403` is the "you declared this global twice and the types do not match" error. It happens most often when two different `.d.ts` files — perhaps one you wrote and one from a dependency — describe the same global differently. The fix is to make them agree, or to stop declaring it in one place.

A subtler version is colliding with a global that already exists in the built-in library. The DOM declares a global `name` (it is `window.name`, a `string`), so declaring your own global `name` clashes with it:

```console
$ cat > shadow.ts <<'EOF'
declare const name: number
EOF

$ tsc --noEmit shadow.ts
shadow.ts(1,15): error TS2451: Cannot redeclare block-scoped variable 'name'.
```

The compiler also prints a second line pointing into `lib.dom.d.ts`, where `name` is already declared — your declaration is fighting the standard library. Built-in global names like `name`, `origin`, `top`, `event`, `length`, and `status` are easy to reach for and each one is already taken. Give your globals distinctive names — `appName`, not `name` — so they never collide with the environment.

```quiz
id: ap-clash-builtin
question: "Why does `declare const name: number` raise an error on its own, with nothing else declaring `name`?"
options:
  - text: "`name` is already a global declared by the DOM library (`window.name`), so your declaration collides with the built-in one"
    correct: true
  - "`name` is a reserved keyword in TypeScript"
  - "A `declare const` always needs an initializer"
  - "`number` is not a valid type for a global"
explain: "The ambient library already declares many globals — `name`, `origin`, `top`, `length`, and more. Declaring your own global with one of those names clashes with the built-in declaration. Choosing a distinctive name avoids the collision entirely."
```

## A declaration is still only a promise

The last pitfall is the one that passes every type-check and then fails. A global declaration contributes a type and no value, so if nothing provides the value at runtime, the compiler is satisfied and the program is not. Declare a global, use it, never set it:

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

Clean, exit zero — the compiler believes `SESSION_ID` is a `string`. But nothing ever assigned it, so running the file throws:

```console runnable
$ tsx promise.ts
```
```text
ReferenceError: SESSION_ID is not defined
```

The declaration promised a value that no code delivered. This is the same lesson as the `declare` keyword in [[declaration-files]]: an ambient declaration describes the world, it does not create anything. When you declare a global, make sure something real — a bundler, a script, an assignment — actually provides it, or the crash you avoided at compile time simply moves to runtime.

```mistakes
- **Leaving ordinary files as scripts.** A code file with no import or export shares its top-level names globally and can collide with another file. Keep every real module a module; reserve script files for deliberate ambient declarations.
- **Declaring the same global in two places.** Two `.d.ts` files describing one global with different types is `TS2403`. Declare each global once, and make dependency and project declarations agree.
- **Naming a global after a built-in.** `name`, `origin`, `top`, `length`, and `event` are already globals. Shadowing one is a clash; a distinctive name is not.
- **Declaring a global you never provide.** The type-check passes and the program throws `ReferenceError` at runtime. A declaration is a promise; keep it with a real value.
```

## Practice

```task
id: ap-fix-leak
title: Stop two files leaking a global
goal: |
  Work in `~/lab/ambient-and-global-types/pitfalls-task`. Two files, `auth.ts` and `cart.ts`, each declare a top-level `const STATE = ...` and are scripts, so compiling them together fails with `TS2451`. Make each file a module by adding `export {}` at the top, so their `STATE` constants are local and the pair type-checks.

  A clean compile of both prints:

  ```
  clean
  ```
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
  - 'The collision is because both files are scripts, sharing the global scope.'
  - 'Add `export {}` as the first line of each file to make it a module.'
  - 'Compile both together: `tsc --noEmit auth.ts cart.ts`.'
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
  Still in `~/lab/ambient-and-global-types/pitfalls-task`, a `config.d.ts` declares the global `MAX_CONNECTIONS` twice — once as `string`, once as `number` — which is `TS2403`. The value is a count, so fix the file so the declaration is a single consistent `number`, and the file type-checks.

  A clean compile prints:

  ```
  clean
  ```
folder: /home/learner/lab/ambient-and-global-types/pitfalls-task
setup: |
  mkdir -p /home/learner/lab/ambient-and-global-types/pitfalls-task
  cat > /home/learner/lab/ambient-and-global-types/pitfalls-task/config.d.ts <<'EOF'
  declare var MAX_CONNECTIONS: string
  declare var MAX_CONNECTIONS: number
  EOF
hints:
  - 'Two declarations of one global must have the same type; here they disagree.'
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
