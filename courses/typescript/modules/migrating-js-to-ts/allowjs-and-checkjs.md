---
id: allowjs-and-checkjs
title: "allowJs and checkJs"
summary: "A migration does not start by renaming files. It starts by letting the compiler see the JavaScript that you already have. `allowJs` brings `.js` files into the program so that they compile next to your `.ts` files, and `checkJs` runs the type checker over them, which finds real bugs in code without a single annotation. This lesson enables both flags on plain JavaScript and reads the `TS6504` that a `.js` root file raises without `allowJs`. It watches `checkJs` catch a method typo through inference alone, switches checking for one file at a time with the `// @ts-check` and `// @ts-nocheck` comments, and meets the flood of implicit `any` errors that `checkJs` raises on untyped parameters. The next lesson quiets that flood with JSDoc."
minutes: 24
objectives:
  - "Bring `.js` files into the program with `allowJs` so that they compile next to `.ts` files"
  - "Read the `TS6504` that a `.js` root file raises when `allowJs` is off"
  - "Type-check JavaScript in place by adding `checkJs`"
  - "Opt a single file in or out with `// @ts-check` and `// @ts-nocheck`"
  - "Expect `checkJs` to report implicit `any` across untyped code, and know why"
sources:
  - title: "TypeScript Handbook: Type Checking JavaScript Files"
    url: https://www.typescriptlang.org/docs/handbook/type-checking-javascript-files.html
  - title: "TSConfig Reference: allowJs"
    url: https://www.typescriptlang.org/tsconfig/#allowJs
  - title: "TSConfig Reference: checkJs"
    url: https://www.typescriptlang.org/tsconfig/#checkJs
resources:
  - title: "TypeScript Handbook: JS Projects Utilizing TypeScript"
    url: https://www.typescriptlang.org/docs/handbook/intro-to-js-ts.html
    kind: docs
    note: "The overview of working in a project that mixes JavaScript and TypeScript. It shows where `allowJs` and `checkJs` fit and the gradual path from one language to the other."
  - title: "TSConfig Reference: maxNodeModuleJsDepth"
    url: https://www.typescriptlang.org/tsconfig/#maxNodeModuleJsDepth
    kind: reference
    note: "The setting that controls how deep `allowJs` follows `.js` files into `node_modules`. It is zero by default, so turning on `allowJs` does not pull the JavaScript of your dependencies into the check."
---

## Two flags, two jobs

TypeScript ignores `.js` files by default. A migration has to change that first, and it does so with two separate flags that are easy to confuse:

- **`allowJs`** lets the compiler read `.js` files. They join the program, take part in imports and are emitted next to your `.ts` files. On its own, it checks nothing. It only stops the compiler from ignoring the JavaScript.
- **`checkJs`** turns the type checker on for those `.js` files. It reports the same errors that it would in a `.ts` file, based entirely on what it can infer from the JavaScript.

A file that the compiler never reads cannot be checked, so `checkJs` needs `allowJs`. You do not have to set both, though. When you leave `allowJs` unset, it defaults to `true` whenever `checkJs` is on. Setting `allowJs` to `false` next to `checkJs` is an error, `TS5052: Option 'checkJs' cannot be specified without specifying option 'allowJs'.` The commands in this lesson pass both flags so that you can see each one.

Set up a plain JavaScript file to work with:

```console runnable
$ mkdir -p ~/lab/migrating-js-to-ts/checkjs

$ cd ~/lab/migrating-js-to-ts/checkjs

$ cat > area.js <<'EOF'
function area(w, h) {
  return w * h
}

console.log(area(3, "four"))
EOF
```

## Without allowJs, a .js root is an error

Point the compiler at that `.js` file with nothing enabled, and it refuses before it even looks at the code:

```console
$ tsc --noEmit area.js
error TS6504: File '/home/learner/lab/migrating-js-to-ts/checkjs/area.js' is a JavaScript file. Did you mean to enable the 'allowJs' option?
  The file is in the program because:
    Root file specified for compilation
error TS6504: File 'area.js' is a JavaScript file. Did you mean to enable the 'allowJs' option?
  The file is in the program because:
    Root file specified for compilation
```

`TS6504` means that the compiler was handed a JavaScript file but is not set up to accept one. It prints the same diagnostic twice, first with the absolute path of the file and then with the path as you typed it. Each copy says why the file is in the program, which is that you named it on the command line as a root file. The message names the fix, which is to enable `allowJs`. A `tsconfig.json` that lists a `.js` file in `files` without the flag raises the same error, with `Part of 'files' list in tsconfig.json` as the reason. An `include` pattern behaves differently and skips `.js` files without a word until `allowJs` is on.

Turn `allowJs` on, and the same command goes quiet:

```console runnable
$ tsc --allowJs --noEmit area.js

$ echo "exit $?"
exit 0
```

`tsc` prints nothing and exits with status 0, even though `area(3, "four")` passes a string where the multiplication wants a number. That bug is still there. `allowJs` only let the file in and did not ask the checker to look at it. For that, you need the second flag.

```quiz
id: ac-two-flags
question: "What is the difference between `allowJs` and `checkJs`?"
options:
  - text: "`allowJs` lets `.js` files into the program, and `checkJs` turns the type checker on for them, because reading and checking are separate jobs"
    correct: true
  - "`allowJs` checks JavaScript loosely and `checkJs` checks it strictly, because both flags run the checker"
  - "They are aliases for the same setting, because each one turns on the other"
  - "`allowJs` is for `.js` and `checkJs` is for `.jsx`, because each flag covers one extension"
explain: "`allowJs` only admits `.js` files so that they compile, and it does no checking. `checkJs` runs the type checker over them. A file must be in the program to be checked, so `checkJs` turns `allowJs` on by default, but `allowJs` never turns on `checkJs`."
```

## checkJs finds real bugs with no annotations

Add `checkJs`, and the compiler checks the JavaScript as if it were TypeScript, using only what it can infer. It catches more than you might expect from code that carries no types. Write a file whose only hint is an inferred string:

```console runnable
$ cat > greet.js <<'EOF'
const project = "switchyard"

console.log(project.toUppercase())
EOF
```

`project` is `const` and assigned a string literal, so the compiler infers its type as the literal `"switchyard"`, and that is enough to know what methods it has. Check it:

```console
$ tsc --allowJs --checkJs --noEmit greet.js
greet.js(3,21): error TS2551: Property 'toUppercase' does not exist on type '"switchyard"'. Did you mean 'toUpperCase'?
```

`TS2551` caught the typo at `(3,21)`, the start of `toUppercase`, and even suggested the fix, `toUpperCase` with a capital C, in a `.js` file without one type annotation. That is what `checkJs` gives you. A whole class of bugs, such as typos, wrong method names and misused built-ins, shows up from inference alone, before you rename anything or write a single type. This is why a migration turns on `checkJs` early, because it buys real safety at little cost.

The `--allowJs` in that command is there for clarity. Drop it, and the result is the same, because `checkJs` turns `allowJs` on by default:

```console
$ tsc --checkJs --noEmit greet.js
greet.js(3,21): error TS2551: Property 'toUppercase' does not exist on type '"switchyard"'. Did you mean 'toUpperCase'?
```

## One file at a time: the pragmas

Turning `checkJs` on for a whole project at once is often too much noise on the first day. Two special comments, called pragmas, let you move file by file instead. Each one overrides the project setting for the one file that it sits in.

`// @ts-check` at the top of a `.js` file opts that file into checking, even when `checkJs` is off. Here only `allowJs` is set, and the file is still checked:

```console runnable
$ cat > one-file.js <<'EOF'
// @ts-check
const port = 8080

console.log(port.toFixed(2).slice())
console.log(port.padStart(5))
EOF
```

```console
$ tsc --allowJs --noEmit one-file.js
one-file.js(5,18): error TS2339: Property 'padStart' does not exist on type '8080'.
```

`checkJs` is off, but `// @ts-check` opted this file in, so the compiler caught `port.padStart(5)` at `(5,18)` with `TS2339`. `padStart` is a string method, and `port` is the number `8080`. The line above it, `port.toFixed(2).slice()`, raised nothing, because `toFixed` returns a string, and `slice` with no arguments is valid on a string. The checker followed both calls. This pragma is how you turn on checking one file at a time, from the bottom of a codebase up. It still needs `allowJs`, because without that flag the file is not in the program, and `tsc` reports `TS6504` instead.

The opposite pragma, `// @ts-nocheck`, opts a file out when `checkJs` is on for the whole project. It is the escape hatch for the one messy file that you are not ready to fix:

```console runnable
$ cat > skip.js <<'EOF'
// @ts-nocheck
const port = 8080

console.log(port.padStart(5))
EOF

$ tsc --allowJs --checkJs --noEmit skip.js

$ echo "exit $?"
exit 0
```

`checkJs` is on, the same `padStart` bug is present, and the compile is silent, because `// @ts-nocheck` suppressed it. Use this rarely, because every `// @ts-nocheck` is a file that the migration has not reached yet.

```quiz
id: ac-pragmas
question: "`checkJs` is off for the project. You add `// @ts-check` to the top of one `.js` file. What happens?"
options:
  - text: "That one file is type-checked and the others stay unchecked, because the pragma overrides the project setting for its file"
    correct: true
  - "Nothing, because a pragma cannot override a disabled `checkJs`"
  - "The whole project switches to `checkJs`, because one pragma changes the project setting"
  - "The file is excluded from the build, because pragmas mark files to skip"
explain: "`// @ts-check` opts one file into checking whatever the project `checkJs` setting is, and `// @ts-nocheck` opts one out. They are the switches for single files that let a migration move forward file by file."
```

## The implicit-any flood

There is a catch, and it is the reason for the next lesson. `checkJs` runs under the same strictness as the rest of the compiler, and by default that includes `noImplicitAny`. Plain JavaScript has no parameter types, so every untyped parameter and every empty array that grows later becomes an implicit `any` error as soon as `checkJs` looks at it:

```console runnable
$ cat > cart.js <<'EOF'
const items = []

function addItem(name, price) {
  items.push({ name, price })
}

addItem("book", 12)

const total = items.reduce((sum, item) => sum + item.price, 0)

console.log(total.toFixed(2))
EOF
```

```console
$ tsc --allowJs --checkJs --noEmit cart.js
cart.js(1,7): error TS7034: Variable 'items' implicitly has type 'any[]' in some locations where its type cannot be determined.
cart.js(3,18): error TS7006: Parameter 'name' implicitly has an 'any' type.
cart.js(3,24): error TS7006: Parameter 'price' implicitly has an 'any' type.
cart.js(9,15): error TS7005: Variable 'items' implicitly has an 'any[]' type.
```

These are four errors, and none of them is a real bug. The compiler only notes that it cannot infer types that it was never given:

- `TS7006` at `(3,18)` and `(3,24)` means that the parameters `name` and `price` have no type.
- `TS7034` at `(1,7)` and `TS7005` at `(9,15)` are one problem seen from two places. `items` starts as an empty array, and its element type comes from later pushes. The only push is inside `addItem`, and the compiler does not follow an array into another function, so at line 9 it cannot tell what `items` holds. `TS7034` marks the declaration, and `TS7005` marks the use.

On a large codebase, the first `checkJs` run gives thousands of these errors, which is why you do not turn `checkJs` on for the whole project and try to read the output. You have two ways forward. You can add the types without touching the runtime with JSDoc comments, which the next lesson covers. Or you can loosen `noImplicitAny` while the port is under way and tighten it again later, which a later lesson in this module covers. The flood does not block you. It is a list of work to do.

```mistakes
- **Setting `allowJs` to `false` next to `checkJs`.** A checked file must be in the program, so `checkJs` turns `allowJs` on by default. An explicit `false` fails with `TS5052`.
- **Expecting `allowJs` alone to catch bugs.** It only lets JavaScript into the program, and the file compiles silently with its bugs intact. Checking is the job of `checkJs` or of a `// @ts-check` pragma.
- **Turning `checkJs` on for the whole project as the first step.** On untyped code, this gives a flood of implicit `any` errors. Move file by file with `// @ts-check`, or loosen `noImplicitAny` first and tighten it later.
- **Treating `// @ts-nocheck` as a fix.** It hides the errors of a file and does not resolve them. Each one marks migration work that is not finished yet.
```

## Practice

```task
id: ac-checkjs-typo
title: Let checkJs catch a typo
goal: |
  Work in `~/lab/migrating-js-to-ts/practice-checkjs`. Write two plain JavaScript files. `typo.js` has `const tag = "release"` and then `console.log(tag.toUppercase())`, with the method name misspelled. `label.js` is the same with the correct `toUpperCase()`. Confirm that `checkJs` reports `TS2551` for `typo.js`, that `label.js` type-checks with no errors and that `label.js` runs.

  One check runs `tsc --allowJs --checkJs --noEmit typo.js` and looks for `TS2551` in its output. Another runs `tsc --allowJs --checkJs --noEmit label.js`, which must report no errors. The output of `tsx label.js` must be exactly:

  ```
  RELEASE
  ```
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-checkjs
hints:
  - 'A `const` assigned a string literal has a type that is precise enough to know its methods, with no annotation needed.'
  - 'The check pipes the output of `tsc` into `grep`, which looks for `TS2551`.'
  - 'Run the correct file with `tsx label.js`.'
checks:
  - name: checkJs catches the typo as TS2551
    run: cd /home/learner/lab/migrating-js-to-ts/practice-checkjs && tsc --allowJs --checkJs --noEmit typo.js 2>&1 | grep -q TS2551 && echo caught
    expect: caught
  - name: The correct version type-checks under checkJs
    run: cd /home/learner/lab/migrating-js-to-ts/practice-checkjs && tsc --allowJs --checkJs --noEmit label.js && echo clean
    expect: clean
  - name: The correct version runs
    run: cd /home/learner/lab/migrating-js-to-ts/practice-checkjs && tsx label.js
    expect: RELEASE
solution: |
  cd ~/lab/migrating-js-to-ts/practice-checkjs
  cat > typo.js <<'EOF'
  const tag = "release"
  console.log(tag.toUppercase())
  EOF
  cat > label.js <<'EOF'
  const tag = "release"
  console.log(tag.toUpperCase())
  EOF
  tsc --allowJs --checkJs --noEmit label.js
  tsx label.js
```

```task
id: ac-pragma-optin
title: Opt one file in with a pragma
goal: |
  Work in `~/lab/migrating-js-to-ts/practice-checkjs`. Write `count.js` that starts with `// @ts-check`, declares `const limit = 10` and then logs `limit.padStart(3)`. Compile it with `checkJs` off, using only `tsc --allowJs --noEmit count.js`, and confirm that the pragma alone makes the compiler report `TS2339` for `padStart` on a number. Then write `nopragma.js` with no pragma, the same `const limit = 10` and a line that logs `String(limit).padStart(3)`. Without the pragma and without `checkJs`, the compiler does not check that file at all.

  One check runs `tsc --allowJs --noEmit count.js` and looks for `TS2339` in its output. Another runs `tsc --allowJs --noEmit nopragma.js`, which must report no errors.
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-checkjs
hints:
  - 'The first line of the file must be exactly `// @ts-check`.'
  - 'Do not pass `--checkJs`, because the point is that the pragma works without it.'
  - 'The check pipes the output of `tsc` into `grep`, which looks for `TS2339`.'
checks:
  - name: The pragma turns checking on for the one file
    run: cd /home/learner/lab/migrating-js-to-ts/practice-checkjs && tsc --allowJs --noEmit count.js 2>&1 | grep -q TS2339 && echo caught
    expect: caught
  - name: Removing the pragma silences it
    run: cd /home/learner/lab/migrating-js-to-ts/practice-checkjs && tsc --allowJs --noEmit nopragma.js && echo clean
    expect: clean
solution: |
  cd ~/lab/migrating-js-to-ts/practice-checkjs
  cat > count.js <<'EOF'
  // @ts-check
  const limit = 10
  console.log(limit.padStart(3))
  EOF
  cat > nopragma.js <<'EOF'
  const limit = 10
  console.log(String(limit).padStart(3))
  EOF
  tsc --allowJs --noEmit count.js
```
