---
id: hoisting-and-the-tdz
title: "Hoisting and the TDZ"
summary: "Before a scope runs, JavaScript sets up its declarations — this is hoisting, and it treats three kinds of name differently. A function declaration is fully hoisted, so you can call it above where it is written; a `var` is hoisted but starts as `undefined`, so using it early is quietly wrong rather than loud; and a `let` or `const` is hoisted into the *temporal dead zone*, unreachable until its declaration line, so using it early throws. This lesson shows each, watches the compiler catch a TDZ access with `TS2448`, and watches the runtime throw the same mistake as a `ReferenceError` when the type-checker is bypassed."
minutes: 25
objectives:
  - "Define hoisting as the setup of declarations before a scope runs"
  - "Call a function declaration before the line that defines it"
  - "Explain why a `var` used before its declaration is `undefined`, not an error"
  - "Describe the temporal dead zone for `let` and `const`"
  - "Recognize `TS2448` at compile time and the `ReferenceError` at runtime for a TDZ access"
sources:
  - title: "MDN: Hoisting"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Hoisting
  - title: "MDN: Temporal dead zone (let)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/let#temporal_dead_zone_tdz
  - title: "MDN: Function declaration"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/function
resources:
  - title: "MDN: var"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/var
    kind: reference
    note: "The declaration whose hoist-to-`undefined` behavior this lesson contrasts with the TDZ. The reference describes exactly how a `var` binding is created at the top of its function scope."
  - title: "TypeScript Handbook: Variable Declarations — let and const"
    url: https://www.typescriptlang.org/docs/handbook/variable-declarations.html#let-declarations
    kind: docs
    note: "TypeScript's framing of why `let` and `const` replaced `var`, including the block scoping and use-before-declaration checks that back the `TS2448` error here."
---

## Hoisting: declarations are set up first

When JavaScript enters a scope, it does a setup pass before running any statements: it registers every declaration in that scope so the names exist. This is **hoisting**. The word suggests declarations are "lifted" to the top, and that is a fair mental model — but the three kinds of declaration are hoisted *differently*, and the differences are exactly what trip people up.

A **function declaration** is hoisted completely — name and body — so you can call it above the line that defines it:

```console runnable
$ mkdir -p ~/lab/closures-and-scope/hoisting

$ cd ~/lab/closures-and-scope/hoisting

$ cat > hoist-fn.ts <<'EOF'
console.log(greet("Ada"))
function greet(name: string) {
  return "hi " + name
}
EOF

$ node hoist-fn.ts
hi Ada
```

The call to `greet` runs *before* the function appears in the source, and it works: the whole function was hoisted, so by the time any statement runs, `greet` is already defined. This is why a file can call helpers declared lower down. (A function stored in a `const` — `const greet = (name) => ...` — is not a function declaration and is **not** hoisted this way; it follows the `const` rule below.)

## var hoists to undefined

A `var` is hoisted too, but only the *name*, not its value. Until the assignment runs, the name exists and holds `undefined`. So using a `var` before its declaration line is not an error — it is quietly `undefined`:

```console runnable
$ cat > hoist-var.ts <<'EOF'
console.log(count)
var count = 5
console.log(count)
EOF

$ node hoist-var.ts
undefined
5
```

The first `console.log` sees `count` already declared (hoisted) but not yet assigned, so it prints `undefined`. After `var count = 5` runs, the second prints `5`. No crash, no warning — just a value that is silently wrong if you expected `5`. This quiet failure is one of the reasons `var` fell out of favor.

```quiz
id: ht-var-undefined
question: "What does `console.log(count)` print when it runs *above* `var count = 5`?"
options:
  - text: "`undefined` — the `var` name is hoisted but its value is not assigned yet"
    correct: true
  - "`5` — the assignment is hoisted with the declaration"
  - "It throws a `ReferenceError`"
  - "`null`"
explain: "Hoisting a `var` creates the binding and initializes it to `undefined`; the assignment stays where it is written. Reading it early gives `undefined`, not an error — the quiet failure `let`/`const` were designed to replace."
```

## let and const: the temporal dead zone

A `let` or `const` is also hoisted — the binding is created when the scope is entered — but it is **not** initialized to `undefined`. From the top of the scope until the declaration line runs, the name is in the **temporal dead zone** (TDZ): it exists, but touching it throws. TypeScript catches the access at compile time:

```console runnable
$ cat > tdz.ts <<'EOF'
console.log(ready)
const ready = true
EOF

$ tsc --noEmit tdz.ts
tdz.ts(1,13): error TS2448: Block-scoped variable 'ready' used before its declaration.
tdz.ts(1,13): error TS2454: Variable 'ready' is used before being assigned.
```

Two errors for one mistake: `TS2448` says `ready` is a block-scoped binding used before its declaration, and `TS2454` adds that it is used before it is assigned. The compiler walked the scope and saw the read happen above the `const` line — a TDZ access it refuses to let through.

The TDZ is a *runtime* reality, not only a compiler rule. Node's type stripping runs a `.ts` file without type-checking it, so it will happily execute code the compiler rejected — and then the engine itself throws:

```console runnable
$ node tdz.ts
```
```text
ReferenceError: Cannot access 'ready' before initialization
```

Same mistake, same line, now a `ReferenceError` at runtime because the engine enforces the TDZ directly. The lesson is twofold: the TDZ is real and will crash a running program, and the compiler is what catches it *before* that happens — which `node file.ts`, running without a type-check, does not do for you.

```quiz
id: ht-tdz
question: "Why does reading a `const` before its declaration line throw, while a `var` gives `undefined`?"
options:
  - text: "A `let`/`const` is hoisted but left uninitialized in the temporal dead zone until its declaration runs; a `var` is initialized to `undefined` when hoisted"
    correct: true
  - "A `const` is not hoisted at all"
  - "A `var` is checked at compile time and a `const` is not"
  - "They behave identically; the difference is only a warning"
explain: "Both are hoisted, but a `var` binding starts as `undefined`, so an early read yields that. A `let`/`const` binding stays uninitialized in the TDZ, so an early read throws — caught as `TS2448` by the compiler and as a `ReferenceError` by the engine."
```

## The practical rule

Declare before you use. With `const` and `let` the compiler and the runtime both enforce it, which is a feature — an early read is almost always a bug, and the TDZ turns a silent `undefined` into a loud error you fix immediately. Function declarations are the one case where using-before-writing is safe and idiomatic, which is why helper functions can sit at the bottom of a file. Everything else reads top to bottom.

```mistakes
- **Thinking hoisting moves your code.** It does not move statements; it sets up declarations before the scope runs. Only a `var`'s value stays behind as `undefined`, and a function declaration's body comes along whole.
- **Relying on a `var` being `undefined` early.** It is a bug that does not announce itself. Use `const`/`let` so an early read is caught instead.
- **Assuming a `const` arrow function is hoisted like a function declaration.** `const f = () => ...` is a `const`; calling it above its line is a TDZ error, not a hoisted call.
- **Trusting `node file.ts` to catch a TDZ.** Node strips types and runs without checking, so it executes code `tsc` rejected and only throws at runtime. Type-check first.
```

## Practice

```task
id: ht-call-above
title: Call a hoisted function from above
goal: |
  Work in `~/lab/closures-and-scope/hoisting`. Write `calc.ts` that, on its first line, calls a function `double(21)` and prints the result — then *declares* `function double(n: number)` returning `n * 2` below that call.

  Because a function declaration is fully hoisted, the call above it works. The output must be exactly:

  ```
  42
  ```
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/hoisting
hints:
  - 'Put `console.log(double(21))` on the first line.'
  - 'Declare `function double(n: number) { return n * 2 }` below it.'
  - 'Use a function *declaration*, not a `const` arrow — only the declaration is hoisted with its body.'
checks:
  - name: The call above the declaration prints the doubled value
    run: cd /home/learner/lab/closures-and-scope/hoisting && node calc.ts
    expect: "42"
solution: |
  cd ~/lab/closures-and-scope/hoisting
  cat > calc.ts <<'EOF'
  console.log(double(21))
  function double(n: number) {
    return n * 2
  }
  EOF
  node calc.ts
```

```task
id: ht-catch-tdz
title: Catch a temporal-dead-zone access
goal: |
  Still in `~/lab/closures-and-scope/hoisting`, write `early.ts` that reads a `const` named `total` on its first line — `console.log(total)` — and declares `const total = 99` on the line below.

  Confirm the compiler rejects the TDZ access. Running `tsc --noEmit early.ts` must report `TS2448`.
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/hoisting
hints:
  - 'The read must come *above* the `const total = 99` line.'
  - 'This is a temporal-dead-zone access: the binding exists but is unreachable until its declaration.'
  - 'Confirm with `tsc --noEmit early.ts 2>&1 | grep -q TS2448`.'
checks:
  - name: The early read is a TS2448 error
    run: cd /home/learner/lab/closures-and-scope/hoisting && tsc --noEmit early.ts 2>&1 | grep -q 'TS2448' && echo caught
    expect: caught
solution: |
  cd ~/lab/closures-and-scope/hoisting
  cat > early.ts <<'EOF'
  console.log(total)
  const total = 99
  EOF
  tsc --noEmit early.ts
```
