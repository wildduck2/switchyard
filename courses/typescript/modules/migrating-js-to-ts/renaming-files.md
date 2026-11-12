---
id: renaming-files
title: "Renaming files"
summary: "Renaming `.js` to `.ts` is the step that makes a file a full TypeScript citizen — and the step that stops being optional about its types. A `.ts` file is always type-checked, with no `checkJs` flag and no pragma, so code that compiled silently as JavaScript can light up with errors the instant its extension changes. This lesson renames a file and reads the two things that break: the implicit-`any` on untyped parameters that `.ts` never tolerates, and the CommonJS `module.exports` that a `.ts` file treats as an undefined name. It fixes both with real annotations and an ESM `export`, and lays out why you rename one leaf file at a time rather than all at once."
minutes: 24
objectives:
  - "Explain that a `.ts` file is always type-checked, unlike an unchecked `.js`"
  - "Read the implicit-`any` errors a rename surfaces on untyped parameters"
  - "Recognize `TS2591` when CommonJS `module.exports` lands in a `.ts` file"
  - "Fix the fallout with type annotations and an ESM `export`"
  - "Sequence a rename from leaf files upward, one at a time"
sources:
  - title: "TypeScript Handbook: Migrating from JavaScript"
    url: https://www.typescriptlang.org/docs/handbook/migrating-from-javascript.html
  - title: "TypeScript tsconfig: noImplicitAny"
    url: https://www.typescriptlang.org/tsconfig/#noImplicitAny
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
resources:
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The annotation syntax you reach for once a file is `.ts` — `name: Type` on parameters and variables, replacing the JSDoc comments the file carried as JavaScript."
  - title: "TypeScript tsconfig: module"
    url: https://www.typescriptlang.org/tsconfig/#module
    kind: reference
    note: "The setting that decides whether the compiler treats your code as ES modules or CommonJS. The native compiler defaults to an ES-module format, which is why a renamed `module.exports` is an undefined name."
---

## The rename changes the contract

For a `.js` file, type-checking is opt-in: off unless `checkJs` or a `// @ts-check` pragma asks for it. For a `.ts` file it is mandatory and automatic. There is no `checkTs` flag because there does not need to be one — a `.ts` file is type-checked, full stop. So the rename is not a cosmetic change of extension. It is the moment a file's types stop being optional.

See it with one function. The same five lines compile silently as `.js` under `allowJs`, then fail as `.ts`:

```console runnable
$ mkdir -p ~/lab/migrating-js-to-ts/rename

$ cd ~/lab/migrating-js-to-ts/rename

$ cat > discount.js <<'EOF'
function discount(price, percent) {
  return price - price * (percent / 100)
}

console.log(discount(50, 10))
EOF

$ tsc --allowJs --noEmit discount.js

$ echo "exit $?"
exit 0
```

Silent as `.js` — `allowJs` admitted it and nothing checked it. Now copy the exact same bytes to a `.ts` file and compile that:

```console runnable
$ cp discount.js discount.ts
```

```console
$ tsc --noEmit discount.ts
discount.ts(1,19): error TS7006: Parameter 'price' implicitly has an 'any' type.
discount.ts(1,26): error TS7006: Parameter 'percent' implicitly has an 'any' type.
```

Identical code, two implicit-`any` errors. No flag changed, no pragma was added — the `.ts` extension alone turned checking on under the default `noImplicitAny`. This is the central fact of renaming: everything `checkJs` would have told you, a `.ts` file tells you unconditionally. The parameters that JavaScript left untyped are now errors you must answer.

```quiz
id: rn-always-checked
question: "You rename `util.js` to `util.ts` and errors appear, though you changed nothing else and `checkJs` is off. Why?"
options:
  - text: "A `.ts` file is always type-checked; `checkJs` only governs `.js` files, so the rename turned on full checking by itself"
    correct: true
  - "The rename corrupted the file's encoding"
  - "`.ts` files default to a stricter `tsconfig` than `.js` files"
  - "You must add `// @ts-check` to `.ts` files too"
explain: "`checkJs` is the switch for JavaScript files only. TypeScript files are checked unconditionally — there is no opt-in and no opt-out short of `// @ts-nocheck`. Renaming a file to `.ts` subjects it to the full checker, which is exactly the point of renaming."
```

## The fix: annotations, not JSDoc

Now that the file is `.ts`, you type it with real syntax rather than JSDoc comments — `name: Type` directly on the parameters. (If the file already carried JSDoc from an earlier migration step, you can delete the comments and move the types inline; both describe the same types.) Annotate the two parameters and the error clears:

```console runnable
$ cat > discount.ts <<'EOF'
function discount(price: number, percent: number): number {
  return price - price * (percent / 100)
}

console.log(discount(50, 10))
EOF

$ tsc --noEmit discount.ts

$ echo "exit $?"
exit 0

$ tsx discount.ts
45
```

Clean, and it runs. The rename forced the question the JavaScript let you dodge, and answering it took two `: number` annotations.

## The other thing that breaks: CommonJS

The second common casualty of a rename is the module system. Plenty of JavaScript uses CommonJS — `require` to import, `module.exports` to export. Those are not keywords; they are variables Node provides at runtime in a CommonJS module. The native compiler treats a `.ts` file as an ES module, where those variables do not exist, so a renamed `module.exports` becomes an undefined name:

```console runnable
$ cat > box.js <<'EOF'
function double(n) {
  return n * 2
}

module.exports = { double }
EOF

$ cp box.js box.ts
```

```console
$ tsc --noEmit box.ts
box.ts(1,17): error TS7006: Parameter 'n' implicitly has an 'any' type.
box.ts(5,1): error TS2591: Cannot find name 'module'. Do you need to install type definitions for node? Try `npm i --save-dev @types/node` and then add 'node' to the types field in your tsconfig.
```

Two errors again: the familiar implicit-`any` on `n`, and `TS2591: Cannot find name 'module'`. The compiler even guesses you might want `@types/node` — because in a Node project `module` *is* a real global with a declared type. But reaching for `@types/node` here would be treating the symptom. The right fix in a migration is to modernize the export: convert CommonJS to an ES `export`, which is what the rest of your TypeScript already uses.

```console runnable
$ cat > box.ts <<'EOF'
export function double(n: number): number {
  return n * 2
}
EOF

$ tsc --noEmit box.ts

$ echo "exit $?"
exit 0
```

The `module.exports = { double }` became `export function double`, the parameter gained its `: number`, and the file is clean. A renamed file is a chance to bring one more corner of the codebase onto ES modules and real types at the same time.

```quiz
id: rn-module-exports
question: "After renaming a CommonJS file to `.ts`, `module.exports = ...` reports `TS2591: Cannot find name 'module'`. What is the best migration fix?"
options:
  - text: "Convert the CommonJS export to an ES `export`, matching the module system the rest of the TypeScript uses"
    correct: true
  - "Install `@types/node` so `module` is defined, and keep `module.exports`"
  - "Add `declare const module: any` to the top of the file"
  - "Rename the file back to `.js`"
explain: "The native compiler treats `.ts` as ES modules, where `module` does not exist. Installing `@types/node` would define the global and silence the error, but it keeps legacy CommonJS; the migration-minded fix is to switch to `export`, modernizing the file as you touch it."
```

## One file at a time, leaves first

You do not rename a whole project in one commit. A rename surfaces errors, and errors are easier to fix a handful at a time. The reliable order is bottom-up: rename a **leaf** file — one that few others import, or that imports little itself — fix its fallout, commit, and move up the dependency graph. Because `allowJs` keeps the still-`.js` files compiling beside your new `.ts` ones, the project builds at every step; you are never stuck in a half-migrated state that will not run. This module's final lesson, a migration plan, sequences a whole project this way, and [[modules]] covers the ES-module mechanics the rename leans on.

```mistakes
- **Renaming the whole tree at once.** You get a wall of errors across dozens of files and no clean checkpoint. Rename one leaf file, fix it, commit, repeat — `allowJs` keeps the rest building meanwhile.
- **Reaching for `@types/node` to silence `module`.** It makes the error vanish without modernizing anything. Unless the file genuinely needs Node globals, convert `module.exports` to `export` instead.
- **Keeping JSDoc type comments after renaming to `.ts`.** They are redundant once you can write `: Type` inline, and two sources of truth drift apart. Move the types into the syntax and delete the comments.
- **Expecting the rename to be purely mechanical.** It flips checking from optional to mandatory, so a file that "worked" as JavaScript can surface real errors. That is the rename doing its job, not breaking your code.
```

## Practice

```task
id: rn-rename-fix
title: Rename and fix the fallout
goal: |
  Work in `~/lab/migrating-js-to-ts/practice-rename`. Create three files. `scale.js` is plain JavaScript: `function scale(value, factor) { return value * factor }` then `console.log(scale(6, 7))`. `untyped.ts` is a verbatim copy of those same lines. `scale.ts` is the same logic with both parameters and the return typed `number`. Confirm `scale.js` compiles silently under `--allowJs`, `untyped.ts` fails with `TS7006`, and `scale.ts` type-checks and runs.

  Running `tsx scale.ts` must print:

  ```
  42
  ```
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-rename
hints:
  - 'As `.js` under `--allowJs` the file is unchecked, so it compiles silently.'
  - 'In the `.ts` file write `value: number, factor: number): number`.'
  - 'Run with `tsx scale.ts`.'
checks:
  - name: The JavaScript compiles unchecked
    run: cd /home/learner/lab/migrating-js-to-ts/practice-rename && tsc --allowJs --noEmit scale.js && echo clean
    expect: clean
  - name: The untyped version fails as TypeScript
    run: cd /home/learner/lab/migrating-js-to-ts/practice-rename && tsc --noEmit untyped.ts 2>&1 | grep -q TS7006 && echo caught
    expect: caught
  - name: The typed .ts type-checks and runs
    run: cd /home/learner/lab/migrating-js-to-ts/practice-rename && tsc --noEmit scale.ts && tsx scale.ts
    expect: '42'
solution: |
  cd ~/lab/migrating-js-to-ts/practice-rename
  cat > scale.js <<'EOF'
  function scale(value, factor) {
    return value * factor
  }

  console.log(scale(6, 7))
  EOF
  cat > untyped.ts <<'EOF'
  function scale(value, factor) {
    return value * factor
  }

  console.log(scale(6, 7))
  EOF
  cat > scale.ts <<'EOF'
  function scale(value: number, factor: number): number {
    return value * factor
  }

  console.log(scale(6, 7))
  EOF
  tsc --allowJs --noEmit scale.js
  tsc --noEmit scale.ts
  tsx scale.ts
```

```task
id: rn-commonjs-to-esm
title: Modernize a CommonJS export on rename
goal: |
  Still in `~/lab/migrating-js-to-ts/practice-rename`, create two files. `cjs.ts` is a CommonJS module copied straight into a `.ts`: `function greet(who) { return "Hi, " + who }` ending with `module.exports = { greet }`. `greet.ts` is the modernized version using `export function greet(who: string): string` and a call `console.log(greet("Ada"))`. Confirm `cjs.ts` reports `TS2591` for `module`, and `greet.ts` type-checks and runs.

  Running `tsx greet.ts` must print:

  ```
  Hi, Ada
  ```
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-rename
hints:
  - 'The native compiler treats `.ts` as ES modules, so `module` is undefined — hence `TS2591`.'
  - 'Replace `module.exports = { greet }` with `export function greet(...)`.'
  - 'Type the parameter: `who: string`.'
checks:
  - name: CommonJS module.exports is TS2591 in a .ts file
    run: cd /home/learner/lab/migrating-js-to-ts/practice-rename && tsc --noEmit cjs.ts 2>&1 | grep -q TS2591 && echo caught
    expect: caught
  - name: The ESM version type-checks and runs
    run: cd /home/learner/lab/migrating-js-to-ts/practice-rename && tsc --noEmit greet.ts && tsx greet.ts
    expect: 'Hi, Ada'
solution: |
  cd ~/lab/migrating-js-to-ts/practice-rename
  cat > cjs.ts <<'EOF'
  function greet(who) {
    return "Hi, " + who
  }

  module.exports = { greet }
  EOF
  cat > greet.ts <<'EOF'
  export function greet(who: string): string {
    return "Hi, " + who
  }

  console.log(greet("Ada"))
  EOF
  tsc --noEmit greet.ts
  tsx greet.ts
```
