---
id: what-a-declaration-file-is
title: "What a declaration file is"
summary: "A declaration file, a file whose name ends in `.d.ts`, carries types and nothing else. It describes the shape of code to the compiler but emits no JavaScript of its own, which is how the compiler can know the API of a library without seeing or running its source. This lesson emits a `.d.ts` beside the `.js` that it describes so you can see the split. It then leaves out the JavaScript with `--emitDeclarationOnly`, and it compiles a `.d.ts` to show that it produces no output."
minutes: 24
objectives:
  - "Explain that a `.d.ts` holds only types and emits no runtime code"
  - "Emit a `.js` and a `.d.ts` from one source and read the difference"
  - "Produce only the types with `--emitDeclarationOnly`"
  - "Recognize that compiling a `.d.ts` emits nothing"
  - "Read the `declare` the compiler writes into an emitted declaration"
sources:
  - title: "TypeScript Handbook: Declaration Files (Introduction)"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/introduction.html
  - title: "TypeScript Handbook: Declaration Files (Do's and Don'ts)"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/do-s-and-don-ts.html
  - title: "TSConfig Reference: emitDeclarationOnly"
    url: https://www.typescriptlang.org/tsconfig/#emitDeclarationOnly
resources:
  - title: "TypeScript Handbook: Type Declarations"
    url: https://www.typescriptlang.org/docs/handbook/2/type-declarations.html
    kind: docs
    note: "Where declaration files come from. A package can bundle them, an `@types` package can provide them, or you can write them by hand. The next module covers the last two."
  - title: "TSConfig Reference: declaration"
    url: https://www.typescriptlang.org/tsconfig/#declaration
    kind: reference
    note: "The flag that turns on `.d.ts` output. This lesson uses it to show the split, and the emitting-declarations lesson of this module uses it for a package of your own."
---

## Two files from one

Every value in a program has two separate lives. At runtime it is JavaScript, such as a function that runs or a constant that holds a value. At compile time it is a type, a description that the compiler checks against. A *declaration file* is that second life written down on its own, a file ending in `.d.ts` that holds the types and none of the code.

The clearest way to see the split is to make the compiler produce both halves at once. Write a small module, and then compile it with `--declaration`:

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

`tsc` printed nothing. The `--declaration` flag asked it to emit a declaration file beside the usual JavaScript, so now there are two outputs next to the source:

```console runnable
$ ls
money.d.ts
money.js
money.ts
```

Read them side by side. The `.js` is the runtime half, the real code, with the types removed:

```console runnable
$ cat money.js
export function format(cents) {
    return "$" + (cents / 100).toFixed(2);
}
export const CURRENCY = "USD";
```

The `.d.ts` is the other half, the types, with the bodies removed:

```console runnable
$ cat money.d.ts
export declare function format(cents: number): string;
export declare const CURRENCY = "USD";
```

Look at what each file kept. `money.js` kept the function body and dropped `: number` and `: string`. `money.d.ts` kept the signature `(cents: number): string` and dropped the body. It has no `return`, because a declaration file describes what `format` is, never how it works. The word `declare` in front of each line says that the value exists somewhere else and that this file holds only its type. `CURRENCY` keeps the literal type `"USD"`, because a `const` cannot change. Together the two files are the module, one to run and one to check against.

```quiz
id: dts-two-halves
question: "What does an emitted `.d.ts` contain that the matching `.js` does not, and vice versa?"
options:
  - text: "The `.d.ts` keeps the signatures without the bodies and the `.js` keeps the bodies without the types, because each file holds one half of the module"
    correct: true
  - "They contain the same thing, because only the file extension differs"
  - "The `.d.ts` keeps the bodies and the `.js` keeps the types, because the compiler reads bodies to check calls"
  - "The `.d.ts` is a minified copy of the `.js`, because declaration files are built for size"
explain: "A declaration file is the type half of a module, signatures with no implementations. The `.js` is the runtime half, implementations with the types removed. Neither is a copy of the other."
```

## Only the types

You do not always want the JavaScript back. Sometimes you need only the declaration, to inspect what the compiler infers or to ship types for code that another tool compiles. For that, add `--emitDeclarationOnly`:

```console runnable
$ rm money.js money.d.ts

$ tsc --declaration --emitDeclarationOnly money.ts

$ ls
money.d.ts
money.ts
```

Only `money.d.ts` came back this time, and there is no `money.js`. The flag emits the type half and skips the runtime half. Earlier modules used this same pair of flags to show an inferred type. `--declaration --emitDeclarationOnly` writes the answer of the compiler into a `.d.ts` that you can read. That file is a real declaration file, the same kind that a library ships.

## A declaration file emits nothing

A `.d.ts` is input only, and it has no output of its own. Give the compiler one directly and nothing comes out:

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

`tsc` printed nothing, and no `types.js` appeared. A declaration file compiles to nothing, because there is nothing in it to run. That is why a `.d.ts` can sit next to a JavaScript library and give the compiler the types of the library without adding a single byte to the code that runs. The types live in the `.d.ts`, and the behavior lives in the `.js`. The compiler reads the `.d.ts` to check your calls, and the `.js` never has to change.

```quiz
id: dts-no-emit
question: "You run `tsc` on a file named `shapes.d.ts`. What JavaScript does it emit?"
options:
  - text: "None, because a declaration file contains only types and has nothing to emit"
    correct: true
  - "A `shapes.js` with empty function bodies, because every signature needs a body at runtime"
  - "A `shapes.js` with the interfaces as objects, because interfaces become runtime values"
  - "It reports an error, because `.d.ts` files cannot be compiled"
explain: "A `.d.ts` holds type information and no runtime code, so compiling it produces no `.js`. That is what lets a declaration file describe a library without being part of it."
```

```mistakes
- **Thinking that a `.d.ts` is a minified or compiled `.js`.** It is the other half, the types with no bodies. The `.js` is the bodies with no types.
- **Expecting a declaration file to run.** It emits nothing and runs nothing. Behavior belongs in a `.ts` or `.js` file, not in a `.d.ts`.
- **Writing a function body in a `.d.ts`.** A declaration describes only signatures. A body there gives `TS1183: An implementation cannot be declared in ambient contexts`.
- **Confusing `--emitDeclarationOnly` with `--declaration`.** `--declaration` emits the `.d.ts` and the `.js`, and adding `--emitDeclarationOnly` emits only the `.d.ts`. You usually want both files when you build a package.
```

## Practice

```task
id: dts-emit-both
title: Emit a declaration beside its JavaScript
goal: |
  Work in `~/lab/declaration-files/intro`. Write `greet.ts` with one exported function, `export function greet(name: string): string`, whose body returns `"hi " + name`. Compile it with `--declaration` so that both `greet.js` and `greet.d.ts` are produced.

  The check runs `tsc --declaration greet.ts` and then looks in `greet.d.ts` for this line, the signature with no body:

  ```
  export declare function greet(name: string): string;
  ```

  A second check looks for `return "hi " + name` in `greet.js`, where the body stays.
setup: |
  mkdir -p /home/learner/lab/declaration-files/intro
hints:
  - 'Compile with `tsc --declaration greet.ts`.'
  - 'The `.d.ts` has no `return` line, only the signature with `declare` in front of it.'
  - 'Read it with `cat greet.d.ts`.'
checks:
  - name: The declaration shows the signature with no body
    run: 'cd /home/learner/lab/declaration-files/intro && tsc --declaration greet.ts && grep -q ''export declare function greet(name: string): string;'' greet.d.ts && echo ok'
    expect: ok
  - name: The JavaScript keeps the body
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
  Work in `~/lab/declaration-files/intro`. Write `shapes.d.ts` with one exported interface `Point` that has the properties `x: number` and `y: number`. Compile only that file with `tsc shapes.d.ts`, and confirm that no `shapes.js` is produced, because a declaration file has no runtime output.

  The check runs `tsc shapes.d.ts` and then prints `no js` only if `shapes.js` does not exist. Its output must be exactly:

  ```
  no js
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-files/intro
hints:
  - 'Put only an `interface` in `shapes.d.ts`, with no code that runs.'
  - 'Run `tsc shapes.d.ts`, and then test for the missing file.'
  - '`test ! -f shapes.js && echo "no js"` prints `no js` only when the file does not exist.'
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
