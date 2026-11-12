---
id: lexical-scope
title: "Lexical scope"
summary: "Scope is the set of names a piece of code can see, and in JavaScript it is *lexical* — fixed by where you write the code, not by how it runs. This lesson traces variable lookup outward through nested functions and blocks along the scope chain, shows shadowing when an inner name reuses an outer one, draws the line between the block scope of `let`/`const` and the function scope of `var`, and watches the compiler reject a name used outside the scope that declares it with `TS2304`."
minutes: 24
objectives:
  - "Define lexical scope and the scope chain"
  - "Trace a name lookup outward through nested functions"
  - "Explain shadowing when an inner declaration reuses an outer name"
  - "Distinguish the block scope of `let`/`const` from the function scope of `var`"
  - "Recognize `TS2304` when a name is used outside the scope that declares it"
sources:
  - title: "MDN: Scope"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Scope
  - title: "TypeScript Handbook: Variable Declarations"
    url: https://www.typescriptlang.org/docs/handbook/variable-declarations.html
  - title: "MDN: Block statement"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/block
resources:
  - title: "MDN: Closures — scope chain"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Closures
    kind: docs
    note: "The guide that names the scope chain and lexical environment this lesson traces by hand. The next lesson on hoisting and the one on closures both build on it."
  - title: "MDN: let"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/let
    kind: reference
    note: "The declaration whose block scope this lesson contrasts with `var`. The reference spells out exactly which enclosing block a `let` binding belongs to."
---

## Scope is fixed by where you write code

**Scope** is the set of names — variables, functions, parameters — that a given piece of code can see. JavaScript uses **lexical scope** (also called static scope): a name's scope is decided by *where it appears in the source text*, before the program ever runs. You can read a function and know what it can see without running it, just by looking at what encloses it.

The rule for a lookup is simple. When code uses a name, the engine looks in the current scope; if the name is not there, it looks in the enclosing scope, then the one enclosing that, outward until it reaches the global scope. That chain of enclosing scopes is the **scope chain**. The first match wins; if nothing matches, it is an error.

Watch a lookup walk outward. `inner` uses two names it never declares:

```console runnable
$ mkdir -p ~/lab/closures-and-scope/lexical

$ cd ~/lab/closures-and-scope/lexical

$ cat > scope.ts <<'EOF'
const planet = "Earth"
function outer() {
  const greeting = "hello"
  function inner() {
    console.log(greeting, planet)
  }
  inner()
}
outer()
EOF

$ node scope.ts
hello Earth
```

`inner` has neither `greeting` nor `planet` of its own. Looking up `greeting`, the engine checks `inner` (absent), then `outer` (found — `"hello"`). Looking up `planet`, it checks `inner` (absent), `outer` (absent), then the global scope (found — `"Earth"`). Both resolve outward along the chain, and the program prints `hello Earth`. Nothing about *how* `inner` was called mattered; only where it was written.

## Shadowing: the nearest declaration wins

Because lookup stops at the first match, an inner scope can declare a name that an outer scope already uses. The inner one **shadows** the outer: inside that scope, the name refers to the inner declaration, and the outer value is untouched.

```console runnable
$ cat > shadow.ts <<'EOF'
const label = "outer"
function show() {
  const label = "inner"
  console.log(label)
}
show()
console.log(label)
EOF

$ node shadow.ts
inner
outer
```

Inside `show`, the lookup for `label` finds the local `const label = "inner"` and stops, so it prints `inner`. The `console.log(label)` at the top level is outside `show` entirely, so it finds the global `label` and prints `outer`. There are two separate bindings named `label`; the inner one exists only inside `show`. Shadowing is legal and sometimes useful, but a name that shadows one from an enclosing scope is easy to misread, so reach for it deliberately.

```quiz
id: ls-chain
question: "A function `inner` uses a name it does not declare. Where does JavaScript look for it?"
options:
  - text: "Outward through each enclosing scope — the scope chain — until it finds the name or reaches global"
    correct: true
  - "Only in the global scope"
  - "In whatever function called `inner`, following the call stack"
  - "Nowhere; using an undeclared name is always an error"
explain: "Lexical scope resolves a name by looking in the current scope, then each enclosing scope outward to global — the scope chain. It follows where the code is written, not which function called it."
```

## Blocks scope `let` and `const`; `var` ignores them

A pair of braces `{ ... }` — the body of an `if`, a loop, or a bare block — is its own scope for `let` and `const`. A binding declared with `let` or `const` inside a block exists only inside that block and vanishes at the closing brace:

```console runnable
$ cat > block.ts <<'EOF'
{
  const secret = 42
  console.log(secret)
}
console.log(typeof secret)
EOF

$ node block.ts
42
undefined
```

Inside the block, `secret` is visible and prints `42`. After the block, `secret` is gone — and `typeof secret` is `"undefined"` rather than a crash only because `typeof` is the one operator allowed to name a variable that does not exist. The `const` was scoped to the block and did not leak out.

The older `var` keyword does **not** respect block scope — a `var` is scoped to the whole enclosing *function* (or to global), no matter how deep the block. That mismatch is the source of a classic bug you will fix later in this module, in the loop-variable trap. For now the rule is: prefer `const`, use `let` when you must reassign, and avoid `var`.

## The compiler enforces scope

Everything above is JavaScript's runtime behavior, but TypeScript checks it statically — a name used outside the scope that declares it is a compile error, caught before the program runs. Reach for a function-local binding from the top level and the compiler stops you:

```console runnable
$ cat > outofscope.ts <<'EOF'
function makeLabel() {
  const inside = "local"
  return inside
}
console.log(inside)
EOF

$ tsc --noEmit outofscope.ts
outofscope.ts(5,13): error TS2304: Cannot find name 'inside'.
```

`inside` is declared inside `makeLabel`, so at the top level it is not in scope. `TS2304: Cannot find name 'inside'` is the compiler walking the same scope chain you did and finding no binding — the static-analysis version of the `undefined` you saw with `typeof secret`, but an error you cannot ship. The value `inside` holds is only reachable by *returning* it, which is exactly what the next lessons on closures are about.

```quiz
id: ls-block
question: "A `const` declared inside `{ ... }` is referenced after the closing brace. What happens?"
options:
  - text: "It is out of scope — the compiler reports `TS2304`, because `const` is block-scoped"
    correct: true
  - "It is visible, because `const` is function-scoped like `var`"
  - "It is visible everywhere, because `const` is global"
  - "The value is `null` outside the block"
explain: "`let` and `const` are block-scoped: they exist only inside the braces that declare them. Used outside, the name is not in scope, and the compiler reports `TS2304`. `var`, by contrast, is function-scoped and would leak out."
```

```mistakes
- **Thinking scope follows the call, not the code.** Lexical scope is fixed by where a function is *written*, not by who calls it. A function sees the variables around its definition, never the caller's locals.
- **Expecting a `let`/`const` to leak out of its block.** It is block-scoped and gone at the closing brace. Only `var` leaks to the enclosing function — a reason to avoid it.
- **Shadowing a name by accident.** Reusing an enclosing name in an inner scope hides the outer one inside that scope. Harmless when deliberate, confusing when not.
- **Reading `TS2304` as a typo-only error.** It also fires when a name is real but out of scope. Check *where* the name is declared, not just how it is spelled.
```

## Practice

```task
id: ls-trace
title: Trace a lookup through two scopes
goal: |
  Work in `~/lab/closures-and-scope/lexical`. Write `nest.ts` with a top-level `const base = 10`, a function `middle` that declares `const step = 5`, and inside it a function `deep` that prints `base + step`. Call `deep` from inside `middle`, and call `middle` at the top level.

  The output must be exactly:

  ```
  15
  ```
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/lexical
hints:
  - '`deep` declares neither `base` nor `step`; it finds them up the scope chain.'
  - '`base` is global, `step` is in `middle` — `deep` sees both.'
  - 'Call `deep()` inside `middle`, then `middle()` at the top level.'
checks:
  - name: It prints the summed value found up the chain
    run: cd /home/learner/lab/closures-and-scope/lexical && node nest.ts
    expect: "15"
solution: |
  cd ~/lab/closures-and-scope/lexical
  cat > nest.ts <<'EOF'
  const base = 10
  function middle() {
    const step = 5
    function deep() {
      console.log(base + step)
    }
    deep()
  }
  middle()
  EOF
  node nest.ts
```

```task
id: ls-out-of-scope
title: Catch an out-of-scope name
goal: |
  Still in `~/lab/closures-and-scope/lexical`, write `leak.ts` with a function `box` that declares `const hidden = "inside"` and does nothing else, then a top-level line `console.log(hidden)` that tries to read `hidden` from outside `box`.

  Confirm the compiler rejects it. Running `tsc --noEmit leak.ts` must report `TS2304`.
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/lexical
hints:
  - 'Declare `hidden` inside `box` only.'
  - 'The top-level `console.log(hidden)` is outside `box`, so `hidden` is not in scope.'
  - 'A clean way to confirm the error code is `tsc --noEmit leak.ts 2>&1 | grep -q TS2304`.'
checks:
  - name: The out-of-scope reference is a TS2304 error
    run: cd /home/learner/lab/closures-and-scope/lexical && tsc --noEmit leak.ts 2>&1 | grep -q 'TS2304' && echo caught
    expect: caught
solution: |
  cd ~/lab/closures-and-scope/lexical
  cat > leak.ts <<'EOF'
  function box() {
    const hidden = "inside"
  }
  console.log(hidden)
  EOF
  tsc --noEmit leak.ts
```
