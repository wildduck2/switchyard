---
id: a-migration-plan
title: "A migration plan"
summary: "The five techniques of this module — `allowJs`, `checkJs`, JSDoc, renaming, the strictness ratchet — are not a menu; they are a sequence, ordered loosest to strictest so the project compiles and ships at every single step. This lesson assembles them into one plan against a real mixed project: a `tsconfig` that admits the JavaScript with `allowJs` and a loose baseline, the same `tsconfig` tightened to `checkJs` and `strict` to reveal exactly which code still owes types, and the JSDoc that closes the gap — each stage a green build you could merge. It ends with the rule that makes the whole thing safe: never a flag day, always one reversible step at a time."
minutes: 26
objectives:
  - "Order the migration techniques loosest-to-strictest as one sequence"
  - "Admit a JavaScript codebase with `allowJs` and a deliberately loose baseline"
  - "Tighten `checkJs` and `strict` to surface exactly the code that still owes types"
  - "Close the remaining gap with JSDoc so a strict build goes green"
  - "Keep every migration step shippable, and never attempt a single flag day"
sources:
  - title: "TypeScript Handbook: Migrating from JavaScript"
    url: https://www.typescriptlang.org/docs/handbook/migrating-from-javascript.html
  - title: "TypeScript tsconfig: allowJs"
    url: https://www.typescriptlang.org/tsconfig/#allowJs
  - title: "TypeScript tsconfig: strict"
    url: https://www.typescriptlang.org/tsconfig/#strict
resources:
  - title: "TypeScript Handbook: What is a tsconfig.json"
    url: https://www.typescriptlang.org/docs/handbook/tsconfig-json.html
    kind: docs
    note: "The file where every migration setting lives — `allowJs`, `checkJs`, `strict`, and the include globs. The plan in this lesson is really a sequence of edits to this one file."
  - title: "TypeScript tsconfig: checkJs"
    url: https://www.typescriptlang.org/tsconfig/#checkJs
    kind: reference
    note: "The switch the plan flips at stage two. Combined with `strict`, it turns the compiler into a worklist generator — every diagnostic is one more piece of JavaScript that still needs a type."
---

## The sequence, not the menu

Each lesson in this module taught one technique. The plan is to apply them in a fixed order, because the order is what keeps the project green the whole way through:

1. **`allowJs`, loose baseline.** Admit the `.js` files so the compiler sees the whole program, with `strict: false` and `checkJs: false`. Nothing is checked yet; nothing breaks. The project now builds through TypeScript.
2. **`checkJs`, file by file.** Turn checking on for the JavaScript — globally, or one file at a time with `// @ts-check`. Real bugs surface from inference alone.
3. **JSDoc the hotspots.** Annotate untyped parameters and shapes in place, quieting the implicit-`any` flood and catching call-site mistakes, all without leaving JavaScript.
4. **Rename, leaf first.** Move `.js` to `.ts` one file at a time, converting JSDoc to inline annotations and CommonJS to ES modules as you go.
5. **Ratchet `strict`.** Enable `noImplicitAny`, then `strictNullChecks`, then the rest, fixing each class of error before the next, until `strict: true` is green.

Every stage is a commit you could ship. You never have a day where the build is red and the team is blocked — the defining failure of migrations that try to do everything at once.

Every setting in that list lives in one file, `tsconfig.json`. Build a small mixed project to walk the plan against:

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

One `.ts` file importing one `.js` file — a codebase mid-migration, with a typed front and an untyped tail.

## Stage one: admit the JavaScript

The first `tsconfig` is deliberately permissive. `allowJs` lets the `.js` file into the program; `strict` and `checkJs` stay off so nothing is judged yet:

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

A clean build with `tsc -p tsconfig.json`, which compiles the project the config describes rather than a single named file. Both files are in the program — `app.ts` is checked, `legacy.js` is merely compiled — and it all runs:

```console runnable
$ tsx src/app.ts
hello-world
```

This is the baseline every migration starts from: the compiler now sees everything, and the loose settings guarantee it is green. You have a foothold.

```quiz
id: mp-baseline
question: "Why does a migration's first `tsconfig` set `strict: false` and `checkJs: false` alongside `allowJs: true`?"
options:
  - text: "`allowJs` admits the JavaScript into the program while the loose settings guarantee a green build, giving a working baseline to tighten from"
    correct: true
  - "Because `allowJs` cannot be combined with `strict` or `checkJs`"
  - "To make the compiler emit faster output"
  - "Because `.js` files can never be type-checked"
explain: "Stage one is about *visibility*, not *judgement*: `allowJs` brings the JavaScript into the program so the compiler sees the whole thing, and leaving `strict`/`checkJs` off keeps the build green. You tighten in later stages from this working baseline."
```

## Stage two: tighten to generate the worklist

Now make the compiler tell you what is left. Flip `checkJs` and `strict` on in the same `tsconfig`, and every remaining diagnostic is one more piece of code that still owes a type:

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

One error, and it is precise: `legacy.js` has an untyped parameter. The strict compiler just handed you the migration's to-do list — not a vague "there is work left," but the exact file, line, and column. `app.ts` raised nothing, because it was written as TypeScript from the start. On a real codebase this is dozens or hundreds of entries, but each one is a specific, fixable thing, and the count only goes down.

## Stage three: close the gap

The error points at `legacy.js`. You have the two tools from earlier lessons: add JSDoc and keep it JavaScript, or rename it to `.ts`. For a file you are not ready to rename, JSDoc closes the gap in place:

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

Green under the *strict* config — `checkJs` and `strict` both on — with the file still plain JavaScript that runs unchanged:

```console runnable
$ tsx src/app.ts
hello-world
```

That is the whole arc in one project: admit the JavaScript, tighten to see the work, do the work, and arrive at a strict build that still runs. Scale it up and the only difference is that stage three is a long loop — fix an entry, rebuild, watch the count fall — rather than a single edit. The deeper configuration knobs are the subject of [[tsconfig-in-depth]], shipping the types you generate is [[declaration-files]], and validating the untyped data that crosses your boundaries is [[runtime-validation]].

```quiz
id: mp-worklist
question: "After stage one is green, you turn on `checkJs` and `strict`. What have you gained?"
options:
  - text: "A precise worklist — every diagnostic names a file and line that still needs a type, and the count only falls as you fix them"
    correct: true
  - "A faster build with fewer files"
  - "Automatic conversion of `.js` files to `.ts`"
  - "Runtime validation of your external data"
explain: "Tightening the config turns the compiler into a worklist generator: each error is one concrete, located piece of remaining work. You fix them down to zero, at which point the strict build is green — the migration's finish line."
```

## Never a flag day

The one rule underneath the whole plan: no flag day. A *flag day* is the all-at-once switch — rename everything, enable full `strict`, fix the thousand errors in one heroic branch that is red for a week and conflicts with everything. It is how migrations stall and get reverted.

The plan's every stage is the opposite: a small, reversible edit that leaves the build green and shippable. `allowJs` on — green, merge. One file renamed — green, merge. `noImplicitAny` on and its errors fixed — green, merge. If a stage turns out badly, you revert one small commit, not a month of work. A migration done this way is never "in progress and broken"; it is a series of finished, shipped improvements that happen to add up to a typed codebase. The native-compiler migration path for large projects, [[the-native-compiler-and-migration]], follows the same incremental spirit at the toolchain level.

```mistakes
- **Attempting a flag day.** Renaming everything and enabling full `strict` in one branch produces a wall of errors, a week-long red build, and a revert. Advance one green, shippable step at a time.
- **Skipping the loose baseline.** Turning on `allowJs` *and* `strict` together as step one floods you before you have a foothold. Get the project green with `allowJs` alone first, then tighten.
- **Doing the stages out of order.** Renaming before you have checked and typed a file just moves the errors into a `.ts` where they are mandatory. Check and JSDoc first; rename a file that is already clean.
- **Treating `checkJs` + `strict` output as failure.** Those diagnostics are the plan working — a located worklist, not a broken build. The number falling to zero is the migration finishing.
```

## Practice

```task
id: mp-baseline-build
title: Stand up the loose baseline
goal: |
  Work in `~/lab/migrating-js-to-ts/practice-plan`. Create `src/util.js` exporting `export function shout(s) { return s.toUpperCase() }` and `src/main.ts` that imports it with `import { shout } from "./util.js"` and prints `shout("go")`. Write a `tsconfig.json` with `allowJs: true`, `checkJs: false`, `strict: false`, `noEmit: true`, and `include: ["src"]`. Confirm `tsc -p tsconfig.json` is clean and the project runs.

  Running `tsx src/main.ts` must print:

  ```
  GO
  ```
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-plan/src
hints:
  - 'The loose baseline admits the `.js` with `allowJs` and checks nothing.'
  - 'Build the project with `tsc -p tsconfig.json`, not a single file name.'
  - 'Run with `tsx src/main.ts`.'
checks:
  - name: The loose baseline builds clean
    run: cd /home/learner/lab/migrating-js-to-ts/practice-plan && printf 'export function shout(s) {\n  return s.toUpperCase()\n}\n' > src/util.js && printf 'import { shout } from "./util.js"\n\nconsole.log(shout("go"))\n' > src/main.ts && printf '%s' '{"compilerOptions":{"allowJs":true,"checkJs":false,"strict":false,"noEmit":true},"include":["src"]}' > tsconfig.json && tsc -p tsconfig.json && echo clean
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
  Still in `~/lab/migrating-js-to-ts/practice-plan`, tighten `tsconfig.json` to `checkJs: true` and `strict: true` (keep `allowJs`, `noEmit`, and the `src` include). Confirm that `tsc -p tsconfig.json` now reports `TS7006` for the untyped `s` in `src/util.js`. Then add a JSDoc `@param {string} s` and `@returns {string}` to `shout` so the strict build goes green again.
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-plan/src
hints:
  - 'The strict config turns the compiler into a worklist — `TS7006` names the untyped parameter.'
  - 'Close the gap in place with JSDoc; the file stays `.js`.'
  - 'The braces-first order is `@param {string} s`.'
checks:
  - name: Tightening surfaces the untyped JavaScript
    run: cd /home/learner/lab/migrating-js-to-ts/practice-plan && printf 'export function shout(s) {\n  return s.toUpperCase()\n}\n' > src/util.js && printf '%s' '{"compilerOptions":{"allowJs":true,"checkJs":true,"strict":true,"noEmit":true},"include":["src"]}' > tsconfig.json && tsc -p tsconfig.json 2>&1 | grep -q TS7006 && echo caught
    expect: caught
  - name: JSDoc closes the gap under strict
    run: cd /home/learner/lab/migrating-js-to-ts/practice-plan && printf '/**\n * @param {string} s\n * @returns {string}\n */\nexport function shout(s) {\n  return s.toUpperCase()\n}\n' > src/util.js && printf '%s' '{"compilerOptions":{"allowJs":true,"checkJs":true,"strict":true,"noEmit":true},"include":["src"]}' > tsconfig.json && tsc -p tsconfig.json && echo clean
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
