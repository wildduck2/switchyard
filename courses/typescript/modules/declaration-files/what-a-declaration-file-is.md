---
id: what-a-declaration-file-is
title: "What a declaration file is"
summary: "A declaration file — a file named `.d.ts` — carries types and nothing else: it describes the shape of code to the compiler but emits no JavaScript of its own, which is how the compiler can know a library's API without ever seeing or running its source. This lesson emits a `.d.ts` beside the `.js` it describes so you can see the split, strips the runtime away with `--emitDeclarationOnly`, and proves a `.d.ts` produces no output by compiling one."
minutes: 24
objectives:
  - "Explain that a `.d.ts` holds only types and emits no runtime code"
  - "Emit a `.js` and a `.d.ts` from one source and read the difference"
  - "Produce only the types with `--emitDeclarationOnly`"
  - "Recognize that compiling a `.d.ts` emits nothing"
  - "Read the `declare` the compiler writes into an emitted declaration"
sources:
  - title: "TypeScript Handbook: Declaration Files — Introduction"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/introduction.html
  - title: "TypeScript Handbook: Declaration Files — Do's and Don'ts"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/do-s-and-don-ts.html
  - title: "TSConfig: emitDeclarationOnly"
    url: https://www.typescriptlang.org/tsconfig/#emitDeclarationOnly
resources:
  - title: "TypeScript Handbook: .d.ts files"
    url: https://www.typescriptlang.org/docs/handbook/2/type-declarations.html
    kind: docs
    note: "Where declaration files come from — bundled with a package, installed from `@types`, or written by hand. This lesson is the first of those three; the others are the subject of [[typing-an-untyped-library]]."
  - title: "TSConfig: declaration"
    url: https://www.typescriptlang.org/tsconfig/#declaration
    kind: reference
    note: "The flag that turns on `.d.ts` emission. This lesson uses it to show the split; emitting declarations for your own package is the whole of a later lesson."
---

## Two files from one

Every value in a program has two separate lives. At **runtime** it is JavaScript — functions that run, constants that hold values. At **compile time** it is a *type* — a description the compiler checks against. A declaration file is that second life written down on its own: a file ending in `.d.ts` that holds the types and none of the code.

The clearest way to see the split is to make the compiler produce both halves at once. Write a tiny module, then compile it with `--declaration`:

```console runnable
$ mkdir -p ~/lab/declaration-files/intro

$ cd ~/lab/declaration-files/intro

$ cat > money.ts <<'EOF'
export function format(cents: number): string {
  return "$" + (cents / 100).toFixed(2)
}

export const CURRENCY = "USD"
EOF

$ tsc --declaration money.ts
```

`tsc` ran silently. The `--declaration` flag asked it to emit a declaration file *alongside* the usual JavaScript, so now there are two outputs next to the source:

```console runnable
$ ls
money.d.ts
money.js
money.ts
```

Read them side by side. The `.js` is the runtime — the real code, with the types erased:

```console runnable
$ cat money.js
export function format(cents) {
    return "$" + (cents / 100).toFixed(2);
}
export const CURRENCY = "USD";
```

The `.d.ts` is the other half — the types, with the *bodies* erased:

```console runnable
$ cat money.d.ts
export declare function format(cents: number): string;
export declare const CURRENCY = "USD";
```

Look at what survived into each. `money.js` kept the function body and dropped `: number` and `: string`. `money.d.ts` kept the signature `(cents: number): string` and dropped the body entirely — there is no `return` in it, because a declaration file describes *what* `format` is, never *how* it works. The word `declare` in front of each line is the compiler saying "this value exists somewhere else; here is only its type." The two files together are the module: one to run, one to check against.

```quiz
id: dts-two-halves
question: "What does an emitted `.d.ts` contain that the matching `.js` does not, and vice versa?"
options:
  - text: "The `.d.ts` keeps the type signatures and drops the function bodies; the `.js` keeps the bodies and drops the types"
    correct: true
  - "They contain the same thing in two file extensions"
  - "The `.d.ts` keeps the bodies; the `.js` keeps the types"
  - "The `.d.ts` is a minified copy of the `.js`"
explain: "A declaration file is the type half of a module: signatures with no implementations. The `.js` is the runtime half: implementations with the types erased. Neither is a copy of the other."
```

## Just the types

You do not always want the JavaScript back. When you only need the declaration — to inspect what the compiler infers, or to ship types for code compiled some other way — add `--emitDeclarationOnly`:

```console runnable
$ rm money.js money.d.ts

$ tsc --declaration --emitDeclarationOnly money.ts

$ ls
money.d.ts
money.ts
```

Only `money.d.ts` came back this time; there is no `money.js` at all. That is the flag's whole job: emit the type half and skip the runtime half. Throughout this course you have used exactly this pair of flags to *reveal* an inferred type — `--declaration --emitDeclarationOnly` writes the compiler's answer into a `.d.ts` you can read. Now you know what that file is: a real declaration file, the same kind a library ships.

## A declaration file emits nothing

The deepest fact about a `.d.ts` is that it is **input only** — it has no output of its own. Hand the compiler one directly and watch nothing come out:

```console runnable
$ cat > types.d.ts <<'EOF'
export interface User {
  id: number
  name: string
}
EOF

$ tsc types.d.ts

$ ls
money.d.ts
money.ts
types.d.ts
```

No `types.js` appeared. A declaration file compiles to *nothing*, because there is nothing in it to run — it is pure description. This is why a `.d.ts` can sit next to a JavaScript library and teach the compiler the library's types without adding a single byte to what ships or runs. The types live in the `.d.ts`; the behavior lives in the `.js`; the compiler reads the first to check your calls and the second never has to change.

```quiz
id: dts-no-emit
question: "You run `tsc` on a file named `shapes.d.ts`. What JavaScript does it emit?"
options:
  - text: "None — a declaration file contains only types, so there is nothing to emit"
    correct: true
  - "A `shapes.js` with empty function bodies"
  - "A `shapes.js` containing the interfaces as objects"
  - "It errors, because `.d.ts` files cannot be compiled"
explain: "A `.d.ts` is pure type information with no runtime code, so compiling it produces no `.js`. That is exactly what lets a declaration file describe a library without being part of it."
```

```mistakes
- **Thinking a `.d.ts` is a minified or compiled `.js`.** It is the opposite half: the types with no bodies. The `.js` is the bodies with no types.
- **Expecting a declaration file to run.** It emits nothing and executes nothing. If you need behavior, it belongs in a `.ts`/`.js`, not a `.d.ts`.
- **Writing a function body in a `.d.ts`.** A declaration only describes signatures. A body there is a type error, not a shortcut.
- **Confusing `--emitDeclarationOnly` with `--declaration`.** `--declaration` emits the `.d.ts` *and* the `.js`; `--emitDeclarationOnly` emits only the `.d.ts`. You usually want the first when building a package.
```

## Practice

```task
id: dts-emit-both
title: Emit a declaration beside its JavaScript
goal: |
  Work in `~/lab/declaration-files/intro`. Write `greet.ts` with a single exported function `export function greet(name: string): string { return "hi " + name }`. Compile it with `--declaration` so both `greet.js` and `greet.d.ts` are produced, then confirm the declaration kept the signature and dropped the body.

  Reading `greet.d.ts` should show exactly:

  ```
  export declare function greet(name: string): string;
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-files/intro
hints:
  - 'Compile with `tsc --declaration greet.ts`.'
  - 'The `.d.ts` has no `return` line — only the signature with `declare`.'
  - 'Read it with `cat greet.d.ts`.'
checks:
  - name: The declaration shows the signature with no body
    run: 'cd /home/learner/lab/declaration-files/intro && tsc --declaration greet.ts && grep -q ''export declare function greet(name: string): string;'' greet.d.ts && echo ok'
    expect: ok
  - name: The runtime JS keeps the body
    run: cd /home/learner/lab/declaration-files/intro && grep -q 'return "hi " + name' greet.js && echo ok
    expect: ok
solution: |
  cd ~/lab/declaration-files/intro
  cat > greet.ts <<'EOF'
  export function greet(name: string): string {
    return "hi " + name
  }
  EOF
  tsc --declaration greet.ts
  cat greet.d.ts
  cat greet.js
```

```task
id: dts-no-output
title: Prove a declaration file emits nothing
goal: |
  Still in `~/lab/declaration-files/intro`, write `shapes.d.ts` containing `export interface Point { x: number; y: number }`. Compile just that file with `tsc shapes.d.ts` and confirm no `shapes.js` is produced — a declaration file has no runtime output.

  Print `no js` to prove the file is absent:

  ```
  no js
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-files/intro
hints:
  - 'Put only an `interface` in `shapes.d.ts` — no runnable code.'
  - 'Run `tsc shapes.d.ts`, then test for the missing file.'
  - 'A `test ! -f shapes.js && echo "no js"` reports whether it stayed absent.'
checks:
  - name: Compiling the d.ts produces no JavaScript
    run: cd /home/learner/lab/declaration-files/intro && tsc shapes.d.ts; test ! -f shapes.js && echo "no js"
    expect: 'no js'
solution: |
  cd ~/lab/declaration-files/intro
  cat > shapes.d.ts <<'EOF'
  export interface Point {
    x: number
    y: number
  }
  EOF
  tsc shapes.d.ts
  test ! -f shapes.js && echo "no js"
```
