---
id: hoisting-and-the-tdz
title: "Hoisting and the TDZ"
summary: "Before a scope runs, JavaScript sets up its declarations. This is hoisting, and it treats three kinds of name differently. A function declaration is hoisted with its body, so you can call it above the line where it is written. A `var` is hoisted but starts as `undefined`, so using it early gives a wrong value without any error. A `let` or `const` is hoisted into the temporal dead zone, where it cannot be used until its declaration line runs, so using it early throws. This lesson shows each case, shows the compiler catching a TDZ access with `TS2448`, and shows the runtime throwing a `ReferenceError` for the same mistake when nothing type-checks the file."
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
  - title: "MDN: let (Temporal Dead Zone)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/let#temporal_dead_zone_tdz
  - title: "MDN: Function declaration"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/function
resources:
  - title: "MDN: var"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/var
    kind: reference
    note: "The declaration that this lesson contrasts with the TDZ. Its Hoisting section says that a `var` declaration is processed before any code in its function or script runs, and that only the declaration is hoisted, so the variable stays `undefined` until the assignment is reached."
  - title: "TypeScript Handbook: Variable Declarations (let Declarations)"
    url: https://www.typescriptlang.org/docs/handbook/variable-declarations.html#let-declarations
    kind: docs
    note: "The handbook's explanation of block scoping. It says that a block-scoped variable cannot be read or written before it is declared, and calls the region before the declaration its temporal dead zone, the rule behind `TS2448` in this lesson."
---

## Hoisting: declarations are set up first

When JavaScript enters a scope, it registers every declaration in that scope before it runs any statement, so the names already exist. This is *hoisting*. The word suggests that declarations are lifted to the top, which is a fair mental model, but the three kinds of declaration are hoisted differently, and those differences are what trip people up.

A function declaration is hoisted with its name and its body, so you can call it above the line that defines it:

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

The call to `greet` runs before the function appears in the source, and it works. The whole function was hoisted, so `greet` is already defined when the first statement runs. This is why a file can call helpers that are declared further down. A function stored in a `const`, such as `const greet = (name: string) => "hi " + name`, is not a function declaration and is not hoisted this way. It follows the `const` rule below.

## A `var` starts as `undefined`

A `var` is hoisted too, but only its name, not its value. Until the assignment runs, the name exists and holds `undefined`. So using a `var` above its declaration line is not an error, and the read gives `undefined`:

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

The first `console.log` sees `count` already declared by hoisting but not yet assigned, so it prints `undefined`. After `var count = 5` runs, the second one prints `5`. There is no crash and no warning at runtime, only a wrong value if you expected `5`. This silent failure is one of the reasons that code stopped using `var`. `tsc` does catch it. Under `strict`, it reports `TS2454: Variable 'count' is used before being assigned.` at `(1,13)`, but `node` never type-checks, so it runs the file without complaint.

```quiz
id: ht-var-undefined
question: "What does `console.log(count)` print when it runs above `var count = 5`?"
options:
  - text: "`undefined`, because the `var` name is hoisted but its value is not assigned yet"
    correct: true
  - "`5`, because the assignment is hoisted with the declaration"
  - "Nothing, because it throws a `ReferenceError` for a variable used before its declaration"
  - "`null`, because a hoisted variable starts empty"
explain: "Hoisting a `var` creates the binding and sets it to `undefined`, and the assignment stays where it is written. Reading it early gives `undefined`, not an error. `let` and `const` were designed to replace that silent failure."
```

## `let`, `const` and the temporal dead zone

A `let` or `const` is also hoisted, because its binding is created when the scope is entered, but it is not set to `undefined`. From the top of the scope until the declaration line runs, the name is in the *temporal dead zone*, or TDZ. The name exists, but any use of it throws. TypeScript catches such an access at compile time:

```console runnable
$ cat > tdz.ts <<'EOF'
console.log(ready)
const ready = true
EOF

$ tsc --noEmit tdz.ts
tdz.ts(1,13): error TS2448: Block-scoped variable 'ready' used before its declaration.
tdz.ts(1,13): error TS2454: Variable 'ready' is used before being assigned.
```

One mistake gives two errors, both at `(1,13)`, which points at `ready` inside the `console.log` call. `TS2448` says that `ready` is a block-scoped binding used before its declaration, and `TS2454` adds that it is used before it is assigned. The compiler saw the read happen above the `const` line, which is a TDZ access, and refused it.

The TDZ is enforced at runtime too, not only by the compiler. Node runs a `.ts` file by stripping its types without checking them, so it runs code that the compiler rejected, and then the engine throws:

```console runnable
$ node tdz.ts
```
```text
ReferenceError: Cannot access 'ready' before initialization
```

The same line now fails with a `ReferenceError` at runtime, because the engine enforces the TDZ itself. So the TDZ crashes a running program, and the compiler is what catches it before that happens. `node file.ts` does not type-check, so it cannot catch it for you.

```quiz
id: ht-tdz
question: "Why does reading a `const` before its declaration line throw, while a `var` gives `undefined`?"
options:
  - text: "A `const` stays uninitialized in the temporal dead zone until its declaration runs, because only a hoisted `var` is set to `undefined`"
    correct: true
  - "A `const` is not hoisted at all, because only `var` and function declarations are hoisted"
  - "A `var` is checked at compile time and a `const` is not, because `var` is the older keyword"
  - "They behave the same, because the difference is only a compiler warning"
explain: "Both are hoisted, but a `var` binding starts as `undefined`, so an early read gives that value. A `let` or `const` binding stays uninitialized in the TDZ, so an early read throws. The compiler reports it as `TS2448`, and the engine throws a `ReferenceError`."
```

## The practical rule

Declare a name before you use it. With `const` and `let`, the compiler and the runtime both enforce that, and this helps you. An early read is almost always a bug, and the TDZ turns a silent `undefined` into an error that you fix at once. Function declarations are the one case where using a name above its definition is safe and common, which is why helper functions can sit at the bottom of a file. Everything else reads from top to bottom.

```mistakes
- **Thinking hoisting moves your code.** Hoisting does not move statements. It sets up declarations before the scope runs. A `var` holds `undefined` until its assignment runs, and a function declaration is ready with its whole body.
- **Relying on a `var` being `undefined` early.** It is a bug that does not announce itself. Use `const` or `let`, so that an early read is caught.
- **Assuming a `const` arrow function is hoisted like a function declaration.** `const f = () => ...` is a `const`, so calling it above its line is a TDZ error, not a hoisted call.
- **Trusting `node file.ts` to catch a TDZ.** Node strips types and runs without checking, so it executes code `tsc` rejected and only throws at runtime. Type-check first.
```

## Practice

```task
id: ht-call-above
title: Call a hoisted function from above
goal: |
  Work in `~/lab/closures-and-scope/hoisting`. Write `calc.ts` with two parts:

  - A first line that prints `double(21)`.
  - Below that call, the function declaration `function double(n: number)`, which returns `n * 2`.

  A function declaration is hoisted with its body, so the call above it works. The output of `node calc.ts` must be exactly:

  ```
  42
  ```
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/hoisting
hints:
  - 'Put `console.log(double(21))` on the first line.'
  - 'Declare `function double(n: number) { return n * 2 }` below it.'
  - 'Use a function declaration, not a `const` arrow function, because only the declaration is hoisted with its body.'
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
  Work in `~/lab/closures-and-scope/hoisting`. Write `early.ts` with `console.log(total)` on its first line and `const total = 99` on the line below. The read happens in the temporal dead zone of `total`, and the compiler rejects it.

  The check runs `tsc --noEmit early.ts`, and its output must contain `TS2448`.
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/hoisting
hints:
  - 'The read must come above the `const total = 99` line.'
  - 'The binding exists, but it cannot be used until its declaration runs.'
  - 'The check searches the `tsc` output for `TS2448`.'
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
