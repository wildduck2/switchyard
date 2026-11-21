---
id: a-migration-plan
title: "A migration plan"
summary: "The five techniques of this module are `allowJs`, `checkJs`, JSDoc, renaming and tightening strictness. They are not a menu to pick from but a sequence, ordered from loosest to strictest, so that the project compiles and ships at every step. This lesson puts them together into one plan for a real mixed project. A `tsconfig` admits the JavaScript with `allowJs` and loose settings. The same `tsconfig`, tightened with `checkJs` and `strict`, then shows which code still needs types, and JSDoc closes the gap. Each stage is a passing build that you could merge. The lesson ends with the rule that makes the whole plan safe, which is to never switch everything at once and to always take one reversible step at a time."
minutes: 26
objectives:
  - "Order the migration techniques from loosest to strictest as one sequence"
  - "Admit a JavaScript codebase with `allowJs` and deliberately loose settings"
  - "Turn on `checkJs` and `strict` to show the code that still needs types"
  - "Close the remaining gap with JSDoc, so that a strict build passes"
  - "Keep every migration step shippable, and never switch everything at once"
sources:
  - title: "TypeScript Handbook: Migrating from JavaScript"
    url: https://www.typescriptlang.org/docs/handbook/migrating-from-javascript.html
  - title: "TSConfig Reference: allowJs"
    url: https://www.typescriptlang.org/tsconfig/#allowJs
  - title: "TSConfig Reference: strict"
    url: https://www.typescriptlang.org/tsconfig/#strict
resources:
  - title: "TypeScript Handbook: What is a tsconfig.json"
    url: https://www.typescriptlang.org/docs/handbook/tsconfig-json.html
    kind: docs
    note: "The file where every migration setting lives, including `allowJs`, `checkJs`, `strict` and the `include` patterns. The plan in this lesson is a sequence of edits to this one file."
  - title: "TSConfig Reference: checkJs"
    url: https://www.typescriptlang.org/tsconfig/#checkJs
    kind: reference
    note: "The switch that the plan turns on at stage two. Together with `strict`, it turns the compiler into a source of work items, where every diagnostic is one more piece of JavaScript that still needs a type."
---

## The sequence, not the menu

Each lesson in this module taught one technique. The plan applies them in a fixed order, because the order is what keeps the build passing the whole way through:

1. **`allowJs` with loose settings.** Admit the `.js` files so that the compiler sees the whole program, with `strict: false` and `checkJs: false`. Nothing is checked yet, and nothing breaks. The project now builds through TypeScript.
2. **`checkJs`, file by file.** Turn checking on for the JavaScript, either for the whole project or one file at a time with `// @ts-check`. Real bugs show up from inference alone.
3. **JSDoc where the errors are.** Annotate untyped parameters and shapes in place. That quiets the flood of implicit `any` errors and catches mistakes at call sites, all without leaving JavaScript.
4. **Rename, leaf files first.** Move `.js` to `.ts` one file at a time, and convert JSDoc to inline annotations and CommonJS to ES modules as you go.
5. **Tighten `strict`.** Enable `noImplicitAny`, then `strictNullChecks`, then the rest, and fix each class of error before the next, until `strict: true` passes.

Every stage is a commit that you could ship. You never have a day when the build fails and the team is blocked, which is the typical failure of migrations that try to do everything at once.

Every setting in that list lives in one file, `tsconfig.json`. Build a small mixed project to try the plan on:

```console runnable
$ mkdir -p ~/lab/migrating-js-to-ts/plan/src

$ cd ~/lab/migrating-js-to-ts/plan

$ cat > src/legacy.js <<'EOF'
export function slugify(text) {
  return text.toLowerCase().replace(/\s+/g, "-")
}
EOF

$ cat > src/app.ts <<'EOF'
import { slugify } from "./legacy.js"

const title: string = "Hello World"

console.log(slugify(title))
EOF
```

One `.ts` file imports one `.js` file. This is a codebase in the middle of a migration, with a typed part and an untyped part.

## Stage one: admit the JavaScript

The first `tsconfig` is loose on purpose. `allowJs` lets the `.js` file into the program, and `strict` and `checkJs` stay off, so that nothing is judged yet:

```console runnable
$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "allowJs": true,
    "checkJs": false,
    "strict": false,
    "noEmit": true
  },
  "include": ["src"]
}
EOF

$ tsc -p tsconfig.json

$ echo "exit $?"
exit 0
```

`tsc -p tsconfig.json` compiles the project that the config describes instead of a single named file, and it reports no errors. Both files are in the program. `app.ts` is checked, and `legacy.js` is read but not checked. The project runs, and `slugify` turns `Hello World` into `hello-world`:

```console runnable
$ tsx src/app.ts
hello-world
```

Every migration starts from here. The compiler now sees everything, and the loose settings make sure that the build passes. You have a starting point.

```quiz
id: mp-baseline
question: "Why does a migration's first `tsconfig` set `strict: false` and `checkJs: false` alongside `allowJs: true`?"
options:
  - text: "To get a passing build to tighten from, because `allowJs` admits the JavaScript while the loose settings judge nothing yet"
    correct: true
  - "To avoid a conflict, because `allowJs` cannot be combined with `strict` or `checkJs`"
  - "To compile faster, because loose settings make the compiler emit output sooner"
  - "To skip the JavaScript, because `.js` files can never be type-checked"
explain: "Stage one is about seeing the code, not judging it. `allowJs` brings the JavaScript into the program so that the compiler sees all of it, and leaving `strict` and `checkJs` off keeps the build passing. The later stages tighten from this working start."
```

## Stage two: tighten to list the work

Now make the compiler tell you what is left. Turn on `checkJs` and `strict` in the same `tsconfig`, and every remaining diagnostic is one more piece of code that still needs a type:

```console runnable
$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "allowJs": true,
    "checkJs": true,
    "strict": true,
    "noEmit": true
  },
  "include": ["src"]
}
EOF
```

```console
$ tsc -p tsconfig.json
src/legacy.js(1,25): error TS7006: Parameter 'text' implicitly has an 'any' type.
```

There is one error, and it is precise. `legacy.js` has an untyped parameter, `text` at `(1,25)`. The strict compiler handed you the to-do list of the migration, with the exact file, line and column instead of a vague sense that work is left. `app.ts` raised nothing, because it was written as TypeScript from the start. On a real codebase, the list has dozens or hundreds of entries, but each one is a specific thing that you can fix, and the count only goes down.

## Stage three: close the gap

The error points at `legacy.js`. You have two tools from earlier lessons. You can add JSDoc and keep the file JavaScript, or you can rename it to `.ts`. For a file that you are not ready to rename, JSDoc closes the gap in place:

```console runnable
$ cat > src/legacy.js <<'EOF'
/**
 * @param {string} text
 * @returns {string}
 */
export function slugify(text) {
  return text.toLowerCase().replace(/\s+/g, "-")
}
EOF

$ tsc -p tsconfig.json

$ echo "exit $?"
exit 0
```

The build passes under the strict config, with both `checkJs` and `strict` on, and the file is still plain JavaScript that runs unchanged:

```console runnable
$ tsx src/app.ts
hello-world
```

That is the whole plan in one project. You admit the JavaScript, tighten to see the work, do the work and end with a strict build that still runs. On a larger project, the only difference is that stage three is a long loop instead of a single edit. You fix an entry, rebuild and watch the count fall. [[tsconfig-in-depth]] covers the other configuration settings, [[declaration-files]] covers shipping the types that you generate, and [[runtime-validation]] covers checking the untyped data that crosses your boundaries.

```quiz
id: mp-worklist
question: "After stage one passes, you turn on `checkJs` and `strict`. What have you gained?"
options:
  - text: "A precise list of work, because every diagnostic names a file and line that still needs a type"
    correct: true
  - "A faster build, because the strict settings skip files"
  - "Converted files, because `checkJs` rewrites `.js` files as `.ts`"
  - "Checked input, because `strict` validates external data at runtime"
explain: "Tightening the config turns the compiler into a source of work items, where each error is one concrete piece of remaining work at a known place. You fix them down to zero, and at that point the strict build passes, which is the finish line of the migration."
```

## Never a flag day

One rule sits under the whole plan, which is to avoid a flag day. A *flag day* is a switch of everything at once. You rename every file, enable full `strict` and fix a thousand errors in one huge branch that fails for a week and conflicts with everything. That is how migrations stall and get reverted.

Every stage of the plan is the opposite, a small, reversible edit that leaves the build passing and shippable. You turn on `allowJs`, the build passes, and you merge. You rename one file, the build passes, and you merge. You turn on `noImplicitAny` and fix its errors, the build passes, and you merge. If a stage goes badly, you revert one small commit, not a month of work. A migration done this way is never in progress and broken. It is a series of finished, shipped improvements that add up to a typed codebase. [[the-native-compiler-and-migration]] covers the move of large projects to the native compiler, which follows the same step-by-step approach for the toolchain.

```mistakes
- **Attempting a flag day.** Renaming everything and enabling full `strict` in one branch gives a wall of errors, a build that fails for a week and a revert. Move forward one passing, shippable step at a time.
- **Skipping the loose start.** Turning on `allowJs`, `checkJs` and `strict` together as step one floods you before you have a starting point. Get the project to pass with `allowJs` alone first, and then tighten.
- **Doing the stages out of order.** Renaming before you have checked and typed a file only moves the errors into a `.ts` file, where they are mandatory. Check the file and add JSDoc first, and then rename a file that already passes.
- **Treating the output of `checkJs` and `strict` as failure.** Those diagnostics show the plan working, as a list of work at known places, not a broken build. The number falling to zero is the migration finishing.
```

## Practice

```task
id: mp-baseline-build
title: Set up the loose starting config
goal: |
  Work in `~/lab/migrating-js-to-ts/practice-plan`. Create `src/util.js` with `export function shout(s) { return s.toUpperCase() }`, and `src/main.ts`, which imports it with `import { shout } from "./util.js"` and prints `shout("go")`. Write a `tsconfig.json` with `allowJs: true`, `checkJs: false`, `strict: false`, `noEmit: true` and `include: ["src"]`. Confirm that `tsc -p tsconfig.json` reports no errors and that the project runs.

  One check runs `tsc -p tsconfig.json`, which must report no errors. The output of `tsx src/main.ts` must be exactly:

  ```
  GO
  ```
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-plan/src
hints:
  - 'The loose config admits the `.js` file with `allowJs` and checks nothing.'
  - 'Build the project with `tsc -p tsconfig.json`, not a single file name.'
  - 'Run it with `tsx src/main.ts`.'
checks:
  - name: The loose config builds with no errors
    run: cd /home/learner/lab/migrating-js-to-ts/practice-plan && tsc -p tsconfig.json && echo clean
    expect: clean
  - name: The mixed project runs
    run: cd /home/learner/lab/migrating-js-to-ts/practice-plan && tsx src/main.ts
    expect: GO
solution: |
  mkdir -p ~/lab/migrating-js-to-ts/practice-plan/src
  cd ~/lab/migrating-js-to-ts/practice-plan
  cat > src/util.js <<'EOF'
  export function shout(s) {
    return s.toUpperCase()
  }
  EOF
  cat > src/main.ts <<'EOF'
  import { shout } from "./util.js"

  console.log(shout("go"))
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "allowJs": true,
      "checkJs": false,
      "strict": false,
      "noEmit": true
    },
    "include": ["src"]
  }
  EOF
  tsc -p tsconfig.json
  tsx src/main.ts
```

```task
id: mp-tighten-and-close
title: Tighten, then close the gap
goal: |
  Work in `~/lab/migrating-js-to-ts/practice-plan`, with the project from the previous task. Tighten `tsconfig.json` to `checkJs: true` and `strict: true`, and keep `allowJs`, `noEmit` and the `src` include. Confirm that `tsc -p tsconfig.json` now reports `TS7006` for the untyped `s` in `src/util.js`. Then add a JSDoc `@param {string} s` and `@returns {string}` to `shout`, so that the strict build passes again.

  One check looks for `"checkJs": true` and `"strict": true` in `tsconfig.json`. Another looks for `@param {string} s` in `src/util.js` and runs `tsc -p tsconfig.json`, which must report no errors.
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-plan/src
hints:
  - 'The strict config lists the work, and `TS7006` names the untyped parameter.'
  - 'Close the gap in place with JSDoc, and keep the file as `.js`.'
  - 'The type comes first, in braces, as in `@param {string} s`.'
checks:
  - name: The config turns on checkJs and strict
    run: cd /home/learner/lab/migrating-js-to-ts/practice-plan && grep -qE '"checkJs":[[:space:]]*true' tsconfig.json && grep -qE '"strict":[[:space:]]*true' tsconfig.json && echo tight
    expect: tight
  - name: JSDoc closes the gap under strict
    run: cd /home/learner/lab/migrating-js-to-ts/practice-plan && grep -qF '@param {string} s' src/util.js && tsc -p tsconfig.json && echo clean
    expect: clean
solution: |
  cd ~/lab/migrating-js-to-ts/practice-plan
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "allowJs": true,
      "checkJs": true,
      "strict": true,
      "noEmit": true
    },
    "include": ["src"]
  }
  EOF
  tsc -p tsconfig.json
  cat > src/util.js <<'EOF'
  /**
   * @param {string} s
   * @returns {string}
   */
  export function shout(s) {
    return s.toUpperCase()
  }
  EOF
  tsc -p tsconfig.json
  tsx src/main.ts
```
