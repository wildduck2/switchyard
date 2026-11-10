---
id: the-repl-and-the-playground
title: The REPL and the Playground
summary: "Two scratchpads for trying things out, and the sharp difference between them. The Node REPL is a JavaScript prompt — it runs expressions and shows their values, but it does not understand a single type annotation. The TypeScript Playground is the opposite: a browser editor that type-checks as you type, shows you the type it infers for any value when you hover, and shows the JavaScript it would emit. Knowing which one answers which question saves you a lot of guessing."
minutes: 20
objectives:
  - Start the Node REPL and evaluate expressions interactively
  - Explain that the REPL runs JavaScript and rejects type annotations
  - Use the TypeScript Playground to type-check and explore code in the browser
  - Read the type the Playground infers for a value by hovering
  - Confirm an inferred type on the command line by emitting a declaration file
sources:
  - title: "Node.js REPL documentation"
    url: https://nodejs.org/api/repl.html
  - title: "TypeScript Playground"
    url: https://www.typescriptlang.org/play
  - title: "tsconfig reference: declaration"
    url: https://www.typescriptlang.org/tsconfig/#declaration
resources:
  - title: "Node REPL commands and special keys"
    url: https://nodejs.org/api/repl.html#commands-and-special-keys
    kind: docs
    note: "Every REPL command (.help, .editor, .load, .exit) and how the prompt evaluates what you type. Skim it once; you will live in this prompt."
  - title: "TypeScript Playground examples"
    url: https://www.typescriptlang.org/play#example/hello-world
    kind: reference
    note: "The in-browser compiler's Examples menu — runnable tours of language features. It is the fastest way to test a snippet without touching your project."
---

## The Node REPL: a JavaScript scratchpad

Type `node` with no file and you get a **REPL** — a Read-Eval-Print Loop. It reads an expression, evaluates it, prints the result, and loops. It is the fastest way to answer "what does this do?" for a line of JavaScript.

```console
$ node
Welcome to Node.js v24.22.2.
Type ".help" for more information.
> 2 + 2
4
> const nums = [3, 1, 2]
undefined
> nums.sort()
[ 1, 2, 3 ]
> nums.map(n => n * 10)
[ 10, 20, 30 ]
> typeof "hello"
'string'
> const p = { id: 1, name: "duck" }
undefined
> p.name
'duck'
> Object.keys(p)
[ 'id', 'name' ]
> .exit
```

A few things to read off that session. An expression like `2 + 2` prints its value, `4`. A statement that produces no value — `const nums = [3, 1, 2]` — prints `undefined`, which is the REPL telling you "that ran, and it evaluated to nothing." After that the name `nums` is in scope, so `nums.sort()` and `nums.map(...)` work on it. The REPL remembers everything you have defined until you leave. `.exit` (or Ctrl-D) quits; the commands that start with a dot are REPL commands, not JavaScript.

This is a genuinely useful tool — but notice what it is a REPL *for*. It is JavaScript. Every line above is plain JavaScript, and the REPL never once looked at a type.

## The REPL does not speak TypeScript

Try to give the REPL a type annotation and it does not understand you:

```console
$ node
> const x: number = 5
Uncaught SyntaxError: Missing initializer in const declaration
```

The REPL read `const x`, then hit the colon and failed, because in JavaScript `const x` must be followed by `=`. The `: number` is TypeScript syntax, and this is a JavaScript prompt. There is no type-checking here and no annotations allowed. So the REPL is the wrong tool for a TypeScript question like "is this assignment allowed?" or "what type does this have?" — it cannot answer either. For those you want the Playground.

```quiz
id: repl-is-javascript
question: "You paste `const total: number = 3` into the Node REPL and get a `SyntaxError`. Why?"
options:
  - The REPL is broken
  - text: "The REPL evaluates JavaScript, which has no type annotations, so the `: number` is a syntax error"
    correct: true
  - "`3` is not a valid number"
  - You must type `let`, not `const`, in the REPL
explain: "The Node REPL is a JavaScript prompt. Type annotations are TypeScript-only syntax, so `: number` is not valid input and the parser fails at the colon. The REPL runs code and shows values; it does not type-check. Use the Playground for type questions."
```

## The TypeScript Playground: type-checking in the browser

The **TypeScript Playground** at `typescriptlang.org/play` is an editor that runs the real compiler in your browser. You type TypeScript on the left; it type-checks continuously and shows the emitted JavaScript on the right. Nothing to install, nothing to save — it is the place to test a snippet or share one with someone else by copying the URL, which encodes your code.

Three things it does that the REPL cannot:

**It reports type errors as you type.** Write `const n: number = "no"` and the `n` gets a red underline; hover it and you see the same message `tsc` prints — `Type 'string' is not assignable to type 'number'.` — with the code `TS2322`. You are seeing the compiler's verdict live — the next lesson is entirely about reading and fixing that error.

**It shows you the type it infers.** Hover over any value and the Playground shows the type the compiler worked out for it, even when you wrote no annotation. Paste this:

```text
const total = 3 + 4
const nums = [1, 2, 3]
const point = { x: 10, y: 20 }
function greet(who: string) {
  return `hi ${who}`
}
const greeting = greet("world")
```

Hover each name and the Playground tells you: `total` is `number`, `nums` is `number[]`, `point` is `{ x: number; y: number }`, `greet` is `(who: string) => string`, and `greeting` is `string` — the compiler followed the return type of `greet` to know what `greeting` must be. You wrote one annotation (`who: string`) and the compiler inferred all the rest. Reading these inferred types is the single fastest way to understand what TypeScript thinks your code means — a habit worth building now, because the whole type system leans on it.

**It shows the emitted JavaScript.** The pane on the right is the `.JS` the compiler would write — the same output you saw from `tsc` earlier in this module, updated live. There is a `.D.TS` tab beside it too, which shows the *declaration file*: the types alone, with the code stripped out. That tab is the next section's trick for reading an inferred type without a browser.

## Reading an inferred type on the command line

You will not always have the Playground open. The compiler can hand you the same inferred types the Playground shows on hover, by emitting a **declaration file** — a `.d.ts` that lists every value's type and nothing else. The flags are `--declaration` (write the `.d.ts`) and `--emitDeclarationOnly` (skip the `.js`):

```console runnable
$ mkdir -p ~/lab/running-typescript/playground

$ cd ~/lab/running-typescript/playground

$ cat > infer.ts <<'EOF'
const total = 3 + 4
const nums = [1, 2, 3]
const point = { x: 10, y: 20 }
function greet(who: string) {
  return `hi ${who}`
}
EOF

$ tsc --declaration --emitDeclarationOnly infer.ts

$ cat infer.d.ts
declare const total: number;
declare const nums: number[];
declare const point: {
    x: number;
    y: number;
};
declare function greet(who: string): string;
```

Every line of that `.d.ts` is an inferred type the compiler committed to — `total: number`, `nums: number[]`, `point: { x: number; y: number }`, `greet(who: string): string` — exactly what the Playground would show if you hovered each one. When a type surprises you and you want the compiler's own answer in writing, this is how you get it.

```quiz
id: repl-declaration
question: You want to see the exact type TypeScript inferred for every value in a file, without opening a browser. Which command gives it to you?
options:
  - "`node --inspect file.ts`"
  - text: "`tsc --declaration --emitDeclarationOnly file.ts`, then read the generated `.d.ts`"
    correct: true
  - "`tsc --noEmit file.ts`"
  - "`node file.ts`"
explain: "`--declaration` emits a `.d.ts` listing every value's type; `--emitDeclarationOnly` skips the JavaScript so you get just the types. That file is the inferred types in writing — the same thing the Playground shows on hover. `--noEmit` writes nothing, and `node` neither checks nor reports types."
```

```mistakes
- **Expecting the Node REPL to type-check.** It runs JavaScript and shows values. It has no opinion about types and rejects annotations outright. For a type question, use the Playground or `tsc`.
- **Treating the REPL's `undefined` as an error.** A statement that produces no value (a `const` declaration, a `console.log`) evaluates to `undefined`, and the REPL prints it. That is normal, not a failure.
- **Thinking the Playground runs on a server.** It compiles in your browser with the real compiler. Your code is in the URL, which is why sharing a Playground link shares the exact code and compiler settings.
- **Forgetting the Playground pins a compiler version.** Its settings let you choose the TypeScript version, so a shared link may type-check differently from your project. When an example behaves oddly, check which version the Playground is set to.
```

## Practice

```task
id: repl-evaluate
title: Use the runtime as a calculator
goal: |
  The non-interactive cousin of the REPL is `node -e '<expression>'`, which evaluates one line and is easy to check.

  Work in `~/lab/running-typescript/playground`. Using `node -e`, print the result of summing the array `[4, 8, 15, 16, 23, 42]` with `reduce`. The output must be the single line `108`.
setup: |
  mkdir -p /home/learner/lab/running-typescript/playground
hints:
  - "`node -e 'console.log(...)'` prints the value you compute."
  - "`[4, 8, 15, 16, 23, 42].reduce((a, b) => a + b, 0)` is the sum."
  - 'Wrap the program in single quotes so the shell leaves it alone.'
checks:
  - name: node evaluates the expression to 108
    run: node -e 'console.log([4, 8, 15, 16, 23, 42].reduce((a, b) => a + b, 0))'
    expect: '108'
solution: |
  node -e 'console.log([4, 8, 15, 16, 23, 42].reduce((a, b) => a + b, 0))'
```

```task
id: repl-confirm-inference
title: Confirm an inferred type in writing
goal: |
  Still in `~/lab/running-typescript/playground`, write `shapes.ts` containing, with NO type annotations on the variables:

  - a `const` named `tags` assigned an array of strings
  - a `const` named `origin` assigned an object with numeric `x` and `y` properties

  Emit a declaration file and confirm the compiler inferred `tags: string[]` and an `origin` whose `x` and `y` are `number`.
setup: |
  mkdir -p /home/learner/lab/running-typescript/playground
hints:
  - 'An array like `["a", "b"]` infers `string[]`; an object like `{ x: 1, y: 2 }` infers numeric members.'
  - 'Emit the types with `tsc --declaration --emitDeclarationOnly shapes.ts`.'
  - 'Read the result with `cat shapes.d.ts`.'
checks:
  - name: The declaration file infers a string array for tags
    run: cd /home/learner/lab/running-typescript/playground && tsc --declaration --emitDeclarationOnly shapes.ts && grep -Eq 'tags:[[:space:]]*string\[\]' shapes.d.ts && echo ok
    expect: ok
  - name: The declaration file infers numeric members for origin
    run: cd /home/learner/lab/running-typescript/playground && grep -Eq 'x:[[:space:]]*number' shapes.d.ts && grep -Eq 'y:[[:space:]]*number' shapes.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/running-typescript/playground
  cat > shapes.ts <<'EOF'
  const tags = ["new", "sale", "featured"]
  const origin = { x: 0, y: 0 }
  EOF
  tsc --declaration --emitDeclarationOnly shapes.ts
  cat shapes.d.ts
```
