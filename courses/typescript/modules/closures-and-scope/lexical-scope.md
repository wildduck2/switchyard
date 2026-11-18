---
id: lexical-scope
title: "Lexical scope"
summary: "Scope is the set of names that a piece of code can see. In JavaScript it is lexical, which means that it is fixed by where you write the code, not by how the code runs. This lesson traces variable lookup outward through nested functions and blocks along the scope chain, and shows shadowing, where an inner name reuses an outer one. It separates the block scope of `let` and `const` from the function scope of `var`, and shows the compiler rejecting a name used outside the scope that declares it with `TS2304`."
minutes: 24
objectives:
  - "Define lexical scope and the scope chain"
  - "Trace a name lookup outward through nested functions"
  - "Explain shadowing when an inner declaration reuses an outer name"
  - "Tell the block scope of `let` and `const` apart from the function scope of `var`"
  - "Recognize `TS2304` when a name is used outside the scope that declares it"
sources:
  - title: "MDN: Scope"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Scope
  - title: "TypeScript Handbook: Variable Declarations"
    url: https://www.typescriptlang.org/docs/handbook/variable-declarations.html
  - title: "MDN: Block statement"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/block
resources:
  - title: "MDN: Closures (Lexical Scoping and Closure Scope Chain)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Closures
    kind: docs
    note: "The guide's Lexical Scoping section shows an inner function reading a variable from its parent, and its Closure Scope Chain section follows the chain of scopes that this lesson traces by hand. The closures lesson later in this module builds on the same page."
  - title: "MDN: let"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/let
    kind: reference
    note: "The declaration whose block scope this lesson contrasts with `var`. The reference lists the braces that can own a `let` binding, such as a block, a `switch`, a `for` header and a function body, and says that it falls back to the module or the global scope when none of them encloses it."
---

## Scope is fixed by where you write code

*Scope* is the set of names, such as variables, functions and parameters, that a piece of code can see. JavaScript uses *lexical scope*, also called static scope. The scope of a name is decided by where it appears in the source text, before the program runs. You can read a function and know what it can see by looking at what encloses it, without running it.

When code uses a name, the engine looks in the current scope. If the name is not there, it looks in the enclosing scope, then in the scope that encloses that one, and so on out to the global scope. That chain of enclosing scopes is the *scope chain*. The first match wins, and if nothing matches, the engine throws a `ReferenceError`.

Watch a lookup walk outward. In this file, `inner` uses two names that it never declares:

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

`inner` has neither `greeting` nor `planet` of its own. To look up `greeting`, the engine checks `inner`, does not find it, and finds `"hello"` in `outer`. To look up `planet`, it checks `inner` and `outer` without a match, and finds `"Earth"` in the global scope. Both names resolve outward along the chain, so the program prints `hello Earth`. How `inner` was called did not matter, only where it was written.

## Shadowing: the nearest declaration wins

Because lookup stops at the first match, an inner scope can declare a name that an outer scope already uses. The inner declaration *shadows* the outer one. Inside that scope, the name refers to the inner declaration, and the outer value is untouched.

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

Inside `show`, the lookup for `label` finds the local `const label = "inner"` and stops, so the first line is `inner`. The `console.log(label)` at the top level is outside `show`, so it finds the top-level `label` and prints `outer`. There are two separate bindings named `label`, and the inner one exists only inside `show`. Shadowing is legal and sometimes useful, but a name that shadows one from an enclosing scope is easy to misread, so use it on purpose or not at all.

```quiz
id: ls-chain
question: "A function `inner` uses a name it does not declare. Where does JavaScript look for it?"
options:
  - text: "Outward through each enclosing scope until it finds the name or reaches the global scope, because lookup follows where the code is written"
    correct: true
  - "Only in the global scope, because a name that is not local must be global"
  - "In the function that called `inner`, because lookup follows the call stack"
  - "Nowhere, because using a name that a function does not declare is always an error"
explain: "Lexical scope resolves a name by looking in the current scope and then in each enclosing scope out to the global scope. That chain is the scope chain. It follows where the code is written, not which function called it."
```

## Blocks scope `let` and `const`, but not `var`

A pair of braces `{ ... }`, such as the body of an `if`, the body of a loop or a bare block, is its own scope for `let` and `const`. A binding declared with `let` or `const` inside a block exists only inside that block and is gone after the closing brace. This file declares `secret` in a bare block and reads it on both sides of the brace:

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

Inside the block, `secret` is visible, so the first line is `42`. After the block, `secret` is gone. `typeof secret` gives the string `"undefined"` instead of throwing, because `typeof` is the one operator that can name a variable that does not exist without a `ReferenceError`. The `const` was scoped to the block and did not leak out. `node` runs this file because it removes the types without checking anything. `tsc` rejects the last line with `TS2304`, as the next section shows.

The older `var` keyword does not respect block scope. A `var` is scoped to the whole enclosing function, or to the global scope, however deep the block. That mismatch causes a well-known bug, which a later lesson in this module, the-loop-variable-trap, fixes. For now the rule is to prefer `const`, to use `let` when you must reassign and to avoid `var`.

## The compiler enforces scope

Everything above is runtime behavior, but TypeScript also checks scope before the program runs. A name used outside the scope that declares it is a compile error. In this file, a top-level line reads a binding that is local to a function:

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

The position `(5,13)` points at `inside` in the `console.log` call. `inside` is declared inside `makeLabel`, so it is not in scope at the top level. `TS2304: Cannot find name 'inside'` means that the compiler walked the same scope chain that you did and found no binding. At runtime this line would throw `ReferenceError: inside is not defined`, and the compiler catches it before anything runs. The only way to get the value of `inside` out of the function is to return it, and the closures lessons build on that.

```quiz
id: ls-block
question: "A `const` declared inside `{ ... }` is referenced after the closing brace. What happens?"
options:
  - text: "It is out of scope, and the compiler reports `TS2304`, because `const` is block-scoped"
    correct: true
  - "It is visible, because `const` is function-scoped like `var`"
  - "It is visible everywhere, because `const` declares a global"
  - "Its value is `null` outside the block, because the binding is cleared at the closing brace"
explain: "`let` and `const` are block-scoped, so they exist only inside the braces that declare them. Outside, the name is not in scope, and the compiler reports `TS2304`. A `var` is function-scoped and would leak out of the block."
```

```mistakes
- **Thinking scope follows the call, not the code.** Lexical scope is fixed by where a function is written, not by who calls it. A function sees the variables around its definition, never the local variables of its caller.
- **Expecting a `let` or `const` to leak out of its block.** It is block-scoped and gone after the closing brace. Only `var` leaks to the enclosing function, which is one reason to avoid it.
- **Shadowing a name by accident.** Reusing an enclosing name in an inner scope hides the outer one inside that scope. It is harmless when deliberate and confusing when not.
- **Reading `TS2304` as an error only for typos.** It also appears when a name is real but out of scope. Check where the name is declared, not only how it is spelled.
```

## Practice

```task
id: ls-trace
title: Trace a lookup through two scopes
goal: |
  Work in `~/lab/closures-and-scope/lexical`. Write `nest.ts` with three parts:

  - The top-level constant `const base = 10`.
  - A function `middle` that declares `const step = 5`, defines a function `deep` that prints `base + step`, and calls `deep()`.
  - A top-level call to `middle()`.

  The output of `node nest.ts` must be exactly:

  ```
  15
  ```
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/lexical
hints:
  - '`deep` declares neither `base` nor `step`, and it finds them up the scope chain.'
  - '`base` is at the top level and `step` is in `middle`, so `deep` sees both.'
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
  Work in `~/lab/closures-and-scope/lexical`. Write `leak.ts` with a function `box` that declares `const hidden = "inside"` and does nothing else, and a top-level line `console.log(hidden)` that tries to read `hidden` from outside `box`. The compiler rejects the read.

  The check runs `tsc --noEmit leak.ts`, and its output must contain `TS2304`.
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/lexical
hints:
  - 'Declare `hidden` inside `box` only.'
  - 'The top-level `console.log(hidden)` is outside `box`, so `hidden` is not in scope.'
  - 'The check searches the `tsc` output for `TS2304`.'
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
