---
id: allowjs-and-checkjs
title: "allowJs and checkJs"
summary: "A migration does not start by renaming files — it starts by letting the compiler see the JavaScript you already have. `allowJs` pulls `.js` files into the program so they compile beside your `.ts`, and `checkJs` turns the type checker loose on them, finding real bugs in code that never gained a single annotation. This lesson enables both flags against plain JavaScript, reads the `TS6504` a stray `.js` root raises without `allowJs`, watches `checkJs` catch a method typo through inference alone, flips one file at a time with the `// @ts-check` and `// @ts-nocheck` pragmas, and meets the implicit-`any` flood that `checkJs` unleashes on untyped parameters — the flood the next lesson quiets with JSDoc."
minutes: 24
objectives:
  - "Pull `.js` files into the program with `allowJs` so they compile beside `.ts`"
  - "Read the `TS6504` a `.js` root file raises when `allowJs` is off"
  - "Type-check JavaScript in place by adding `checkJs`"
  - "Opt a single file in or out with `// @ts-check` and `// @ts-nocheck`"
  - "Expect `checkJs` to surface implicit-`any` across untyped code, and know why"
sources:
  - title: "TypeScript Handbook: Type Checking JavaScript Files"
    url: https://www.typescriptlang.org/docs/handbook/type-checking-javascript-files.html
  - title: "TypeScript tsconfig: allowJs"
    url: https://www.typescriptlang.org/tsconfig/#allowJs
  - title: "TypeScript tsconfig: checkJs"
    url: https://www.typescriptlang.org/tsconfig/#checkJs
resources:
  - title: "TypeScript Handbook: JS Projects Utilizing TypeScript"
    url: https://www.typescriptlang.org/docs/handbook/intro-to-js-ts.html
    kind: docs
    note: "The overview of working in a mixed JavaScript/TypeScript project — where `allowJs` and `checkJs` fit, and the gradual path from one to the other."
  - title: "TypeScript tsconfig: maxNodeModuleJsDepth"
    url: https://www.typescriptlang.org/tsconfig/#maxNodeModuleJsDepth
    kind: reference
    note: "The knob that controls how deep `allowJs` follows `.js` files into `node_modules`. Zero by default, so turning on `allowJs` does not drag your dependencies' JavaScript into the check."
---

## Two flags, two jobs

TypeScript ignores `.js` files by default. A migration has to change that first, and it does so with two separate flags that are easy to confuse:

- **`allowJs`** lets the compiler *read* `.js` files — they join the program, resolve imports, and emit alongside your `.ts`. On its own it does no checking; it just stops the compiler from pretending the JavaScript is not there.
- **`checkJs`** turns the type checker *on* for those `.js` files. It reports the same errors it would in a `.ts` file, driven entirely by what it can infer from the JavaScript.

The order matters: `checkJs` does nothing without `allowJs`, because a file the compiler never reads cannot be checked. You enable `allowJs` to see the code, then `checkJs` to judge it.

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

Point the compiler straight at that `.js` file with nothing enabled, and it refuses before it even looks at the code:

```console
$ tsc --noEmit area.js
error TS6504: File 'area.js' is a JavaScript file. Did you mean to enable the 'allowJs' option?
  The file is in the program because:
    Root file specified for compilation
```

`TS6504` is the compiler telling you it was *handed* a JavaScript file but is not configured to accept one. (It prints the same diagnostic a second time with the file's absolute path — one message, shown twice.) The message names the exact cure: enable `allowJs`. This is the error you hit the moment you add a `.js` file to a `tsconfig` `include` without the flag, so learn to recognize it.

Turn `allowJs` on, and the same command goes quiet:

```console runnable
$ tsc --allowJs --noEmit area.js

$ echo "exit $?"
exit 0
```

Silent, exit 0 — even though `area(3, "four")` passes a string where the multiplication wants a number. That bug is still there. `allowJs` only let the file *in*; it did not ask the checker to look at it. For that you need the second flag.

```quiz
id: ac-two-flags
question: "What is the difference between `allowJs` and `checkJs`?"
options:
  - text: "`allowJs` lets `.js` files into the program; `checkJs` turns the type checker on for them — and `checkJs` does nothing without `allowJs`"
    correct: true
  - "`allowJs` checks JavaScript loosely and `checkJs` checks it strictly; either works alone"
  - "They are aliases for the same setting"
  - "`allowJs` is for `.js`, `checkJs` is for `.jsx`"
explain: "`allowJs` only admits `.js` files so they compile; it does no checking. `checkJs` is what runs the type checker over them, and it has nothing to check unless `allowJs` first brought the files into the program."
```

## checkJs finds real bugs with no annotations

Add `checkJs` and the compiler checks the JavaScript as if it were TypeScript, using only what it can infer. It catches more than you might expect from code that carries no types. Write a file whose only hint is an inferred string:

```console runnable
$ cat > greet.js <<'EOF'
const project = "switchyard"

console.log(project.toUppercase())
EOF
```

`project` is `const` and assigned a string literal, so the compiler infers its type as the literal `"switchyard"` — and that is enough to know what methods it has. Check it:

```console
$ tsc --allowJs --checkJs --noEmit greet.js
greet.js(3,21): error TS2551: Property 'toUppercase' does not exist on type '"switchyard"'. Did you mean 'toUpperCase'?
```

`TS2551` caught the typo and even suggested the fix — `toUpperCase`, not `toUppercase` — in a `.js` file with not one type annotation. That is the payoff of `checkJs`: a whole class of bugs (typos, wrong method names, misused built-ins) surfaces from inference alone, before you rename anything or write a single type. This is why a migration turns on `checkJs` early: it buys real safety cheaply.

## One file at a time: the pragmas

Turning `checkJs` on for a whole project at once is often too much noise on day one. Two comment pragmas let you move file by file instead, overriding the project setting for the one file they sit in.

`// @ts-check` at the top of a `.js` file opts *that file* into checking even when `checkJs` is off. Here only `allowJs` is set, yet the file is still checked:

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

`checkJs` is *off*, but `// @ts-check` opted this file in, so the compiler caught `port.padStart(5)` — `padStart` is a string method and `port` is the number `8080` (`TS2339`). Note the line above it, `port.toFixed(2).slice()`, raised nothing: `toFixed` returns a string, and `slice` with no arguments is valid on a string. The checker reasoned through both. This pragma is how you light up checking one file at a time, from the bottom of a codebase up.

The opposite pragma, `// @ts-nocheck`, opts a file *out* when `checkJs` is on globally — the escape hatch for the one gnarly file you are not ready to fix:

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

`checkJs` is on, the same `padStart` bug is present, and the compile is silent — `// @ts-nocheck` suppressed it. Reach for this sparingly: every `// @ts-nocheck` is a file the migration has not actually reached yet.

```quiz
id: ac-pragmas
question: "`checkJs` is off for the project. You add `// @ts-check` to the top of one `.js` file. What happens?"
options:
  - text: "That single file is type-checked, overriding the project setting; the others stay unchecked"
    correct: true
  - "Nothing — a pragma cannot override a disabled `checkJs`"
  - "The whole project switches to `checkJs`"
  - "The file is excluded from the build"
explain: "`// @ts-check` opts one file into checking regardless of the project `checkJs` setting, and `// @ts-nocheck` opts one out. They are the per-file switches that let a migration advance file by file."
```

## The implicit-any flood

There is a catch, and it is the reason the next lesson exists. `checkJs` runs under the same strictness as the rest of the compiler, and by default that includes `noImplicitAny`. Plain JavaScript has no parameter types, so every untyped parameter and every empty-array-that-grows becomes an implicit-`any` error the moment `checkJs` looks at it:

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

Four errors, none of them a real bug — just the compiler noting it cannot infer types it was never given. On a large codebase this is thousands of errors on the first `checkJs` run, and it is why you do not flip `checkJs` on globally and try to read the output. You have two ways forward: add the types without touching the runtime, using JSDoc comments — the subject of the next lesson, on JSDoc types — or loosen `noImplicitAny` while the port is in flight and ratchet it back up, which the tightening-strictness lesson covers. The flood is not a wall; it is a to-do list.

```mistakes
- **Setting `checkJs` without `allowJs`.** `checkJs` has nothing to check unless `allowJs` first admits the `.js` files. Enable `allowJs`, then layer `checkJs` on top.
- **Expecting `allowJs` alone to catch bugs.** It only lets JavaScript into the program; the file compiles silently with its bugs intact. Checking is `checkJs`'s job, or a `// @ts-check` pragma's.
- **Flipping `checkJs` on globally as step one.** On untyped code this is an implicit-`any` avalanche. Move file by file with `// @ts-check`, or loosen `noImplicitAny` first and tighten it later.
- **Treating `// @ts-nocheck` as a fix.** It hides a file's errors, it does not resolve them. Each one marks unfinished migration work, not a file that is done.
```

## Practice

```task
id: ac-checkjs-typo
title: Let checkJs catch a typo
goal: |
  Work in `~/lab/migrating-js-to-ts/practice-checkjs`. Write two plain-JavaScript files. `typo.js` has `const tag = "release"` then `console.log(tag.toUppercase())` — the method misspelled. `label.js` is the same with the correct `toUpperCase()`. Confirm `checkJs` reports `TS2551` for `typo.js`, that `label.js` type-checks cleanly, and that `label.js` runs.

  Running `tsx label.js` must print:

  ```
  RELEASE
  ```
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-checkjs
hints:
  - 'A `const` assigned a string literal is typed precisely enough to know its methods — no annotation needed.'
  - 'Redirect stderr so the grep sees the diagnostic: `2>&1`.'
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
  Still in `~/lab/migrating-js-to-ts/practice-checkjs`, write `count.js` that starts with `// @ts-check`, declares `const limit = 10`, and then calls `limit.padStart(3)`. Compile it with `checkJs` OFF — only `tsc --allowJs --noEmit count.js` — and confirm the pragma alone makes the compiler report `TS2339` for `padStart` on a number.
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-checkjs
hints:
  - 'The first line of the file must be exactly `// @ts-check`.'
  - 'Do not pass `--checkJs`; the whole point is that the pragma works without it.'
  - 'Redirect stderr with `2>&1` before the grep.'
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
