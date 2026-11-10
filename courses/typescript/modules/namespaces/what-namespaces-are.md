---
id: what-namespaces-are
title: "What namespaces are"
summary: "A namespace is TypeScript's own pre-module way to group code under one name: the `namespace` keyword wraps declarations in a block, their `export`ed members hang off a single object, and that object is built at runtime by an emitted function — TypeScript calls these *internal modules*, and they predate the `import`/`export` modules the language now shares with JavaScript. This lesson writes a namespace, runs it, compiles it to read the function TypeScript emits, and explains why ES modules replaced namespaces for almost everything you write today."
minutes: 24
objectives:
  - "Define a namespace and access its `export`ed members through a dotted path"
  - "Explain that a namespace is a value built at runtime, not an erased type"
  - "Read the emitted JavaScript and recognise the namespace's object-building function"
  - "Explain why only `export`ed members appear on the namespace object"
  - "State why ES modules replaced namespaces as the default way to organise code"
sources:
  - title: "TypeScript Handbook: Namespaces"
    url: https://www.typescriptlang.org/docs/handbook/namespaces.html
  - title: "TypeScript Handbook: Namespaces and Modules"
    url: https://www.typescriptlang.org/docs/handbook/namespaces-and-modules.html
  - title: "Node.js: TypeScript type stripping"
    url: https://nodejs.org/api/typescript.html#type-stripping
resources:
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
    kind: docs
    note: "The modern, file-based system that replaced namespaces. The next lessons keep pointing back here, because the answer to 'should I use a namespace?' is almost always 'use a module instead' — covered in depth by the modules module."
  - title: "MDN: JavaScript modules"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Modules
    kind: reference
    note: "The ECMAScript modules that namespaces lost to. Namespaces are a TypeScript-only construct; `import`/`export` are part of the JavaScript language itself, which is a large part of why they won."
---

## A name for a group of code

Before JavaScript had modules, a program that spanned many files had one shared space for names: the global scope. Two files that both declared `format` collided. The usual fix was to hang everything off one global object — `MyApp.format`, `MyApp.parse` — so each library occupied a single name. TypeScript baked that pattern into the language with the `namespace` keyword. A namespace is a named block; the declarations you mark `export` inside it become members you reach through a dotted path.

```console runnable
$ mkdir -p ~/lab/namespaces/intro

$ cd ~/lab/namespaces/intro

$ cat > geometry.ts <<'EOF'
namespace Geometry {
  export const pi = 3.14159
  export function circleArea(r: number): number {
    return pi * r * r
  }
  function squared(n: number): number {
    return n * n
  }
  export function squareArea(side: number): number {
    return squared(side)
  }
}
console.log(Geometry.circleArea(2))
console.log(Geometry.squareArea(3))
EOF

$ tsx geometry.ts
12.56636
9
```

`Geometry` is one name holding three exported members — `pi`, `circleArea`, `squareArea` — reached as `Geometry.circleArea(2)`. Inside the block, exported members see each other without the prefix: `circleArea` calls the bare `pi`, and `squareArea` calls the bare `squared`. That `squared` is **not** exported, and that distinction matters in a moment.

TypeScript's own name for a namespace is an *internal module* — "internal" because, unlike a file-based module, it does not correspond to a file; you can reopen the same namespace in as many files as you like and they all contribute to one object. The keyword used to be `module` itself; `namespace` was added later to stop the confusion with ES modules, and it is the spelling to use.

## It is a value, built at runtime

An interface or a type alias is erased: it exists only while the compiler runs and leaves no trace in the output. A namespace is different. It is a **value** — a real object that has to exist when the program runs — so TypeScript emits code to build it. Compile the file and read what comes out:

```console runnable
$ tsc geometry.ts

$ cat geometry.js
"use strict";
var Geometry;
(function (Geometry) {
    Geometry.pi = 3.14159;
    function circleArea(r) {
        return Geometry.pi * r * r;
    }
    Geometry.circleArea = circleArea;
    function squared(n) {
        return n * n;
    }
    function squareArea(side) {
        return squared(side);
    }
    Geometry.squareArea = squareArea;
})(Geometry || (Geometry = {}));
console.log(Geometry.circleArea(2));
console.log(Geometry.squareArea(3));
```

There is the whole mechanism. A `var Geometry` is declared, then a function runs immediately and receives that variable (or a fresh `{}` if it is undefined — `Geometry || (Geometry = {})`). Inside, each `export`ed declaration is assigned onto the object: `Geometry.pi`, `Geometry.circleArea`, `Geometry.squareArea`. The unexported `squared` is just a local function in that scope — it is never assigned to `Geometry`, so nothing outside the block can reach it. That is the rule made concrete: **export puts a member on the object; no export keeps it private.** The `Geometry || (Geometry = {})` at the bottom is what lets the same namespace be reopened — a second block for `Geometry` would receive the object the first one built, and add to it.

```quiz
id: wna-what-emits
question: "You compile a file containing `namespace Geometry { ... }`. What appears in the emitted `.js`?"
options:
  - text: "A function that runs immediately and assigns the exported members onto a `Geometry` object"
    correct: true
  - "Nothing — a namespace is a type and erases like an interface"
  - "A class named `Geometry` with static methods"
  - "An `import` statement pulling `Geometry` from another file"
explain: "A namespace is a value, so the compiler emits code to build it: a `var` plus an immediately-invoked function that assigns each exported member onto the object. Only types erase; a namespace leaves real runtime code behind."
```

## Why it needs a compile step

Because a namespace emits runtime code, a tool that only *strips* types cannot handle it. Node's built-in TypeScript support is exactly such a tool — it deletes annotations and runs what is left, emitting nothing of its own — so it refuses a namespace outright:

```console runnable
$ node geometry.ts
```
```text
SyntaxError [ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX]: TypeScript namespace declaration is not supported in strip-only mode
```

`ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` is Node saying the file holds a construct that compiles to runtime code rather than vanishing. The two ways to run a namespace file are `tsx` (which compiles, as the first example did) or a real `tsc` build followed by running the emitted `.js`:

```console runnable
$ node geometry.js
12.56636
9
```

The compiled `geometry.js` runs anywhere, because it is plain JavaScript with the namespace already built. Throughout this module, reach for `tsx` whenever a file contains a `namespace` — a plain `node file.ts` will reject it.

```quiz
id: wna-why-tsx
question: "Why does `node geometry.ts` reject a file that contains a namespace?"
options:
  - text: "Node only strips type syntax, and a namespace needs real code emitted to build its object"
    correct: true
  - "Node cannot read `.ts` files at all"
  - "The namespace is missing an `export`"
  - "Namespaces require an internet connection to resolve"
explain: "Node's type-stripping removes annotations and emits nothing. A namespace compiles to a runtime object, which stripping cannot produce, so Node reports `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`. Use `tsx`, or `tsc` then run the `.js`."
```

## Why modules replaced them

Namespaces solved the global-collision problem, but ES modules solve it better, and they are part of JavaScript rather than a TypeScript invention. With modules, each file is its own scope: names are private unless `export`ed, and you pull in exactly what you need with `import`. There is no shared global object to append to, so there are no accidental collisions, and a bundler can see precisely which exports a file uses and drop the rest — tree-shaking that a single growing namespace object defeats. Tooling across the whole ecosystem, from Node to browsers to every bundler, speaks modules natively.

So the modern guidance is blunt: for code you write, use modules, which the [[modules]] module covers in full. Namespaces have not disappeared — you will still read them in declaration files and older codebases, and there are a few niches where they genuinely fit — but they are something you *recognise and occasionally maintain*, not the tool you reach for to organise a new project. The rest of this module teaches you to read them fluently, merge them when that is the right call, and convert them to modules when it is not.

```mistakes
- **Thinking a namespace is just a type.** It is a value with runtime code behind it. That is why `node file.ts` rejects it and why it shows up in the emitted `.js`.
- **Expecting unexported members to be reachable.** Only `export`ed declarations attach to the namespace object. An unexported `function squared` is private to the block, exactly as the emit shows.
- **Reaching for a namespace to organise new code.** Use an ES module. A namespace is for reading legacy code and a few declaration-file patterns, not for structuring a fresh project.
- **Confusing `namespace` with the old `module` keyword.** They mean the same internal-module construct; `namespace` is the current spelling. The word `module` in modern TypeScript means an ES module — a different thing.
```

## Practice

```task
id: wna-build-a-namespace
title: Build and run a namespace
goal: |
  Work in `~/lab/namespaces/temps`. Write `temps.ts` with a `namespace Temp` that exports `function cToF(c: number): number` (returns `c * 9 / 5 + 32`) and `function fToC(f: number): number` (returns `(f - 32) * 5 / 9`). Call both and print:

  ```
  212
  100
  ```

  Run it with `tsx` (a namespace cannot run under `node file.ts`).
setup: |
  mkdir -p /home/learner/lab/namespaces/temps
hints:
  - 'Put both functions inside `namespace Temp { ... }` and mark each `export`.'
  - 'Print `Temp.cToF(100)` then `Temp.fToC(212)`.'
  - 'Run with `tsx temps.ts`; `node temps.ts` would reject the namespace.'
checks:
  - name: Both converters print through the namespace
    run: cd /home/learner/lab/namespaces/temps && tsx temps.ts
    expect: |
      212
      100
  - name: It uses a namespace
    run: cd /home/learner/lab/namespaces/temps && grep -q 'namespace Temp' temps.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/namespaces/temps
  cat > temps.ts <<'EOF'
  namespace Temp {
    export function cToF(c: number): number {
      return c * 9 / 5 + 32
    }
    export function fToC(f: number): number {
      return (f - 32) * 5 / 9
    }
  }
  console.log(Temp.cToF(100))
  console.log(Temp.fToC(212))
  EOF
  tsx temps.ts
```

```task
id: wna-read-the-emit
title: See what a namespace emits
goal: |
  Still in `~/lab/namespaces/temps`, compile `temps.ts` with `tsc` and confirm the emitted `temps.js` builds a runtime object — it should contain the immediately-invoked `(function (Temp) { ... })(Temp || (Temp = {}))` wrapper that marks a namespace emit.
setup: |
  mkdir -p /home/learner/lab/namespaces/temps
hints:
  - 'Run `tsc temps.ts` to produce `temps.js` beside it.'
  - 'The emitted file ends with `(Temp || (Temp = {}))`.'
  - 'Grep the `.js` for that wrapper.'
checks:
  - name: The emit builds a namespace object
    run: cd /home/learner/lab/namespaces/temps && tsc temps.ts && grep -q 'Temp || (Temp = {})' temps.js && echo found
    expect: found
  - name: The compiled JavaScript runs under node
    run: cd /home/learner/lab/namespaces/temps && node temps.js
    expect: |
      212
      100
solution: |
  cd ~/lab/namespaces/temps
  tsc temps.ts
  cat temps.js
  node temps.js
```
