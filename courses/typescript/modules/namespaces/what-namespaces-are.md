---
id: what-namespaces-are
title: "What namespaces are"
summary: "A namespace is the way TypeScript grouped code under one name before modules. The `namespace` keyword wraps declarations in a block, the members marked `export` become properties of one object, and an emitted function builds that object at runtime. TypeScript calls these internal modules, and they are older than the `import` and `export` modules that the language now shares with JavaScript. This lesson writes a namespace, runs it, compiles it to read the function that TypeScript emits and explains why ES modules replaced namespaces for almost everything you write today."
minutes: 24
objectives:
  - "Define a namespace and reach its exported members through a dotted path"
  - "Explain that a namespace is a value built at runtime, not an erased type"
  - "Read the emitted JavaScript and recognize the function that builds the namespace object"
  - "Explain why only exported members appear on the namespace object"
  - "State why ES modules replaced namespaces as the default way to organize code"
sources:
  - title: "TypeScript Handbook: Namespaces"
    url: https://www.typescriptlang.org/docs/handbook/namespaces.html
  - title: "TypeScript Handbook: Namespaces and Modules"
    url: https://www.typescriptlang.org/docs/handbook/namespaces-and-modules.html
  - title: "Node.js: Type Stripping"
    url: https://nodejs.org/api/typescript.html#type-stripping
resources:
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
    kind: docs
    note: "The file-based system that replaced namespaces. The next lessons keep pointing back here, because the answer to whether you should use a namespace is almost always to use a module instead. [[modules]] covers modules in depth."
  - title: "MDN: JavaScript Modules"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Modules
    kind: reference
    note: "The ECMAScript modules that won over namespaces. Namespaces exist only in TypeScript, and `import` and `export` are part of JavaScript itself, which is a large part of why modules won."
---

## A name for a group of code

Before JavaScript had modules, a program that spanned many files had one shared space for names, which was the global scope. Two files that both declared `format` clashed. The usual fix was to put everything on one global object, such as `MyApp.format` and `MyApp.parse`, so that each library took a single name. TypeScript built that pattern into the language with the `namespace` keyword. A namespace is a named block, and the declarations that you mark `export` inside it become members that you reach through a dotted path.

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

`Geometry` is one name that holds three exported members, `pi`, `circleArea` and `squareArea`, and you reach them as `Geometry.circleArea(2)`. Inside the block, members see each other without the prefix. `circleArea` uses the plain `pi`, and `squareArea` calls the plain `squared`. That `squared` is not exported, and the difference matters in a moment. `Geometry.circleArea(2)` prints `3.14159 * 2 * 2`, which is `12.56636`, and `Geometry.squareArea(3)` prints `9`.

The old TypeScript name for a namespace is an *internal module*. It is internal because, unlike a file-based module, it does not match a file. You can reopen the same namespace in as many files as you like, and they all add to one object. The keyword used to be `module`. `namespace` was added later to end the confusion with ES modules, and since TypeScript 6 the `module` spelling is an error, `TS1540`.

## It is a value, built at runtime

An interface or a type alias is erased. It exists only while the compiler runs and leaves no trace in the output. A namespace is different. It is a value, a real object that has to exist when the program runs, so TypeScript emits code to build it. Compile the file and read what comes out:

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

That is the whole mechanism. The `"use strict"` line comes from strict mode, which is on by default. A `var Geometry` is declared, and then a function runs immediately and receives that variable, or a new `{}` if the variable is undefined, which is what `Geometry || (Geometry = {})` does. Inside, each exported declaration is assigned to the object as `Geometry.pi`, `Geometry.circleArea` and `Geometry.squareArea`. Inside `circleArea`, the plain `pi` became `Geometry.pi`. The unexported `squared` is only a local function in that scope. It is never assigned to `Geometry`, so nothing outside the block can reach it. So `export` puts a member on the object, and leaving it out keeps the member private. The `Geometry || (Geometry = {})` at the bottom also lets you reopen the same namespace. A second block for `Geometry` would receive the object that the first one built and add to it.

```quiz
id: wna-what-emits
question: "You compile a file containing `namespace Geometry { ... }`. What appears in the emitted `.js`?"
options:
  - text: "A function that runs immediately and assigns the exported members to a `Geometry` object, because a namespace is a value"
    correct: true
  - "Nothing, because a namespace is a type and is erased like an interface"
  - "A class named `Geometry` with static methods, because namespaces compile to classes"
  - "An `import` statement that loads `Geometry` from another file, because a namespace is a module"
explain: "A namespace is a value, so the compiler emits code to build it. It writes a `var` and a function that runs immediately and assigns each exported member to the object. Only types are erased, and a namespace leaves real runtime code behind."
```

## Why it needs a compile step

Because a namespace emits runtime code, a tool that only strips types cannot handle it. The TypeScript support built into Node is such a tool. It deletes annotations and runs what is left, without emitting any code of its own, so it refuses a namespace:

```console runnable
$ node geometry.ts
```
```text
SyntaxError [ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX]: TypeScript namespace declaration is not supported in strip-only mode
```

`node` prints nothing on stdout. The error on stderr first shows the source with `>` marks on the namespace lines, and then the line above. `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` means that the file holds a construct that compiles to runtime code instead of disappearing. There are two ways to run a namespace file. One is `tsx`, which compiles, as the first example did. The other is a real `tsc` build followed by running the emitted `.js`:

```console runnable
$ node geometry.js
12.56636
9
```

The compiled `geometry.js` runs anywhere, because it is plain JavaScript with the code that builds the namespace. Throughout this module, use `tsx` whenever a file contains a `namespace`, because a plain `node file.ts` rejects it.

```quiz
id: wna-why-tsx
question: "Why does `node geometry.ts` reject a file that contains a namespace?"
options:
  - text: "Node only strips type syntax, and a namespace needs emitted code to build its object"
    correct: true
  - "Node cannot read `.ts` files at all, because it runs only JavaScript"
  - "The namespace is missing an `export`, because Node runs only exported namespaces"
  - "A namespace must live in a `.d.ts` file, because Node loads namespaces only from declarations"
explain: "Type stripping in Node removes annotations and emits nothing. A namespace compiles to a runtime object, which stripping cannot produce, so Node reports `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`. Use `tsx`, or run `tsc` and then the `.js`."
```

## Why modules replaced them

Namespaces solved the problem of clashing globals, but ES modules solve it better, and they are part of JavaScript instead of a TypeScript invention. With modules, each file is its own scope. Names are private unless exported, and you load only what you need with `import`. There is no shared global object to add to, so nothing clashes by accident. A bundler can also see which exports a file uses and drop the rest, which is called tree-shaking, and one growing namespace object defeats it. Node, browsers and every bundler support modules directly.

So the modern advice is plain. For code that you write, use modules, which [[modules]] covers in full. Namespaces have not disappeared. You will still read them in declaration files and older codebases, and they fit a few narrow cases. But they are something that you recognize and sometimes maintain, not the tool for organizing a new project. The rest of this module teaches you to read them, merge them when that is the right call and convert them to modules when it is not.

```mistakes
- **Thinking that a namespace is only a type.** It is a value with runtime code behind it. That is why `node file.ts` rejects it and why it shows up in the emitted `.js`.
- **Expecting unexported members to be reachable.** Only exported declarations become properties of the namespace object. An unexported `function squared` is private to the block, as the emit shows.
- **Reaching for a namespace to organize new code.** Use an ES module. A namespace is for reading legacy code and a few declaration file patterns, not for structuring a new project.
- **Writing the old `module` keyword for a namespace.** `module Geometry { }` once meant the same as `namespace Geometry { }`, but TypeScript 6 and later reject it with `TS1540`. The word module in modern TypeScript means an ES module, which is a different thing.
```

## Practice

```task
id: wna-build-a-namespace
title: Build and run a namespace
goal: |
  Work in `~/lab/namespaces/temps`. Write `temps.ts` with a `namespace Temp` that exports `function cToF(c: number): number`, which returns `c * 9 / 5 + 32`, and `function fToC(f: number): number`, which returns `(f - 32) * 5 / 9`. Print `Temp.cToF(100)` and then `Temp.fToC(212)`. Run it with `tsx`, because a namespace cannot run under `node file.ts`.

  One check looks for `namespace Temp` in `temps.ts`. The output of `tsx temps.ts` must be exactly:

  ```
  212
  100
  ```
setup: |
  mkdir -p /home/learner/lab/namespaces/temps
hints:
  - 'Put both functions inside `namespace Temp { ... }` and mark each `export`.'
  - 'Print `Temp.cToF(100)` and then `Temp.fToC(212)`.'
  - 'Run it with `tsx temps.ts`, because `node temps.ts` would reject the namespace.'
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
  Work in `~/lab/namespaces/temps`, with the `temps.ts` from the previous task. Compile it with `tsc` and confirm that the emitted `temps.js` builds a runtime object. It should contain the `(function (Temp) { ... })(Temp || (Temp = {}))` wrapper that marks a namespace emit.

  One check runs `tsc temps.ts` and looks for `Temp || (Temp = {})` in `temps.js`. The output of `node temps.js` must be exactly:

  ```
  212
  100
  ```
setup: |
  mkdir -p /home/learner/lab/namespaces/temps
hints:
  - 'Run `tsc temps.ts` to produce `temps.js` beside it.'
  - 'The emitted file ends with `(Temp || (Temp = {}))`.'
  - 'Search the `.js` for that wrapper with `grep`.'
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
