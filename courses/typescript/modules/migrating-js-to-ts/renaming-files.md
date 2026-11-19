---
id: renaming-files
title: "Renaming files"
summary: "Renaming `.js` to `.ts` is the step that makes a file full TypeScript, and the step after which its types are no longer optional. A `.ts` file is always type-checked, with no `checkJs` flag and no pragma, so code that compiled silently as JavaScript can show errors as soon as its extension changes. This lesson renames a file and reads the two things that break. One is the implicit `any` on untyped parameters, which a `.ts` file never accepts. The other is the CommonJS `module.exports`, which is an unknown name when no Node types are loaded. It fixes both with real annotations and an ES module `export`, and explains why you rename one leaf file at a time instead of all at once."
minutes: 24
objectives:
  - "Explain that a `.ts` file is always type-checked, unlike an unchecked `.js` file"
  - "Read the implicit `any` errors that a rename reveals on untyped parameters"
  - "Recognize `TS2591` when CommonJS `module.exports` lands in a `.ts` file"
  - "Fix the fallout with type annotations and an ES module `export`"
  - "Order a rename from leaf files upward, one at a time"
sources:
  - title: "TypeScript Handbook: Migrating from JavaScript"
    url: https://www.typescriptlang.org/docs/handbook/migrating-from-javascript.html
  - title: "TSConfig Reference: noImplicitAny"
    url: https://www.typescriptlang.org/tsconfig/#noImplicitAny
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
resources:
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The annotation syntax that you use once a file is `.ts`, which is `name: Type` on parameters and variables. It replaces the JSDoc comments that the file carried as JavaScript."
  - title: "TSConfig Reference: types"
    url: https://www.typescriptlang.org/tsconfig/#types
    kind: reference
    note: "The setting that decides which `@types` packages load. It defaults to `[]`, so `@types/node` loads only when you list `node`, which is why `module` is an unknown name in this lesson."
---

## The rename changes the contract

For a `.js` file, type-checking is opt-in. It is off unless `checkJs` or a `// @ts-check` pragma asks for it. For a `.ts` file, it is mandatory and automatic. There is no `checkTs` flag, because a `.ts` file is always type-checked. So the rename is not a cosmetic change of extension. It is the moment when the types of a file stop being optional.

See it with one function. The same five lines compile silently as `.js` under `allowJs` and then fail as `.ts`:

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

As `.js`, the file compiles silently, because `allowJs` admitted it and nothing checked it. Now copy the same bytes to a `.ts` file and compile that:

```console runnable
$ cp discount.js discount.ts
```

```console
$ tsc --noEmit discount.ts
discount.ts(1,19): error TS7006: Parameter 'price' implicitly has an 'any' type.
discount.ts(1,26): error TS7006: Parameter 'percent' implicitly has an 'any' type.
```

The same code gives two implicit `any` errors, at `(1,19)` for `price` and at `(1,26)` for `percent`. No flag changed, and no pragma was added. The `.ts` extension alone turned checking on, under the default `noImplicitAny`. This is the central fact of renaming. Everything that `checkJs` would have told you, a `.ts` file tells you every time. The parameters that JavaScript left untyped are now errors that you must answer.

```quiz
id: rn-always-checked
question: "You rename `util.js` to `util.ts` and errors appear, though you changed nothing else and `checkJs` is off. Why?"
options:
  - text: "A `.ts` file is always type-checked, because `checkJs` controls only `.js` files"
    correct: true
  - "The rename corrupted the file, because renaming changes its encoding"
  - "`.ts` files read a stricter `tsconfig`, because each extension has its own settings"
  - "The file needs `// @ts-check`, because `.ts` files are unchecked without it"
explain: "`checkJs` is the switch for JavaScript files only. TypeScript files are always checked, with no opt-in and no opt-out except `// @ts-nocheck`. Renaming a file to `.ts` puts it under the full checker, which is the point of renaming."
```

## The fix: annotations, not JSDoc

Now that the file is `.ts`, you type it with real syntax instead of JSDoc comments, writing `name: Type` directly on the parameters. If the file already carried JSDoc from an earlier migration step, you can delete the comments and move the types inline, because both describe the same types. Annotate the two parameters, and the errors clear:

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

`tsc` reports no errors, and `tsx` prints `45`, which is 50 minus 10 percent of 50. The rename forced the question that the JavaScript let you avoid, and answering it took two `: number` annotations and a return type.

## The other thing that breaks: CommonJS

The second thing that often breaks in a rename is the module system. Plenty of JavaScript uses CommonJS, with `require` to import and `module.exports` to export. Those are not keywords. They are variables that Node provides at runtime in a CommonJS module, and their types come from `@types/node`. The `types` option defaults to `[]`, so no Node types are loaded, and a renamed `module.exports` becomes an unknown name:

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

There are two errors again. One is the familiar implicit `any` on `n` at `(1,17)`. The other is `TS2591: Cannot find name 'module'` at `(5,1)`. The error is the same with `--module commonjs`, because the module format is not the cause. The missing declaration is. The compiler even suggests `@types/node`, because in a Node project with those types loaded, `module` is a declared global. But adding `@types/node` here would only treat the symptom. The right fix in a migration is to modernize the export and convert CommonJS to an ES `export`, which is what the rest of your TypeScript already uses.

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

The `module.exports = { double }` became `export function double`, the parameter got its `: number`, and the file reports no errors. A renamed file is a chance to bring one more corner of the codebase onto ES modules and real types at the same time.

```quiz
id: rn-module-exports
question: "After renaming a CommonJS file to `.ts`, `module.exports = ...` reports `TS2591: Cannot find name 'module'`. What is the best migration fix?"
options:
  - text: "Convert the CommonJS export to an ES `export`, because that matches the module system that the rest of the TypeScript uses"
    correct: true
  - "Load `@types/node` and keep `module.exports`, because the error only asks for a declaration"
  - "Add `declare const module: any` at the top, because a declaration removes the error"
  - "Rename the file back to `.js`, because CommonJS cannot live in TypeScript"
explain: "With no Node types loaded, nothing declares `module`. Loading `@types/node` would declare the global and silence the error, but it keeps the legacy CommonJS. The fix that moves the migration forward is to switch to `export` and modernize the file while you are in it."
```

## One file at a time, leaves first

You do not rename a whole project in one commit. A rename reveals errors, and errors are easier to fix a few at a time. The reliable order is from the bottom up. Rename a leaf file, which is one that imports little itself, fix what breaks, commit and move up the dependency graph. Because `allowJs` keeps the remaining `.js` files compiling next to your new `.ts` files, the project builds at every step, and you are never stuck in a half-migrated state that will not run. The last lesson of this module plans a whole project this way, and [[modules]] covers the ES module details that the rename depends on.

```mistakes
- **Renaming the whole tree at once.** You get a wall of errors across dozens of files and no clean checkpoint. Rename one leaf file, fix it, commit and repeat, while `allowJs` keeps the rest building.
- **Loading `@types/node` only to silence `module`.** It removes the error without modernizing anything. Unless the file needs Node globals for other reasons, convert `module.exports` to `export` instead.
- **Keeping JSDoc type comments after renaming to `.ts`.** They are redundant once you can write `: Type` inline, and two copies of the same types drift apart. Move the types into the syntax and delete the comments.
- **Expecting the rename to be purely mechanical.** It switches checking from optional to mandatory, so a file that worked as JavaScript can show real errors. That is the rename doing its job, not breaking your code.
```

## Practice

```task
id: rn-rename-fix
title: Rename and fix the fallout
goal: |
  Work in `~/lab/migrating-js-to-ts/practice-rename`. Create three files. `scale.js` is plain JavaScript with `function scale(value, factor) { return value * factor }` and then `console.log(scale(6, 7))`. `untyped.ts` is an exact copy of those lines. `scale.ts` is the same logic with both parameters and the return typed `number`. Confirm that `scale.js` compiles silently under `--allowJs`, that `untyped.ts` fails with `TS7006` and that `scale.ts` type-checks and runs.

  One check runs `tsc --allowJs --noEmit scale.js`, which must report no errors. Another runs `tsc --noEmit untyped.ts` and looks for `TS7006` in its output. A third runs `tsc --noEmit scale.ts` and then `tsx scale.ts`, whose output must be exactly:

  ```
  42
  ```
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-rename
hints:
  - 'As `.js` under `--allowJs`, the file is unchecked, so it compiles silently.'
  - 'In the `.ts` file, write `scale(value: number, factor: number): number`.'
  - 'Run it with `tsx scale.ts`.'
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
  Work in `~/lab/migrating-js-to-ts/practice-rename`. Create two files. `cjs.ts` is a CommonJS module copied straight into a `.ts` file, with `function greet(who) { return "Hi, " + who }` and then `module.exports = { greet }`. `greet.ts` is the modernized version, with `export function greet(who: string): string` and a call `console.log(greet("Ada"))`. Confirm that `cjs.ts` reports `TS2591` for `module` and that `greet.ts` type-checks and runs.

  One check runs `tsc --noEmit cjs.ts` and looks for `TS2591` in its output. Another runs `tsc --noEmit greet.ts` and then `tsx greet.ts`, whose output must be exactly:

  ```
  Hi, Ada
  ```
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-rename
hints:
  - 'No Node types are loaded, so nothing declares `module`, which is `TS2591`.'
  - 'Replace `module.exports = { greet }` with `export function greet(...)`.'
  - 'Type the parameter as `who: string`.'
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
