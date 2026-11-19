---
id: the-declare-keyword
title: "The declare keyword"
summary: "The `declare` keyword introduces an ambient declaration. It tells the compiler that a value exists and gives its type, but it emits no code to create the value. The value has to come from somewhere that the compiler cannot see, such as a script tag, a constant that a build step fills in or a global that the runtime adds. This lesson declares an ambient `const` and `function` and shows that they are gone from the emitted JavaScript. It then shows the `TS2304` error that you get without them, and it runs a program whose declared global comes from a preload."
minutes: 25
objectives:
  - "Give a value that exists elsewhere a type with `declare`"
  - "Confirm that an ambient declaration emits no runtime code"
  - "See the `TS2304` error that appears when a global is used without a declaration"
  - "Treat `declare` as a promise that something at runtime has to keep"
  - "Declare the common kinds, such as `const`, `function` and `class`"
sources:
  - title: "TypeScript Handbook: Declaration Reference, Global Variables"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/by-example.html#global-variables
  - title: "TypeScript Modules Reference: Ambient Modules"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#ambient-modules
  - title: "MDN: globalThis"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/globalThis
resources:
  - title: "TypeScript Handbook: Declaration Reference"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/by-example.html
    kind: docs
    note: "A list of `declare` forms, such as global variables, functions, objects with properties and classes. Use it when you need to describe a specific runtime shape."
  - title: "MDN: Global Object"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Global_object
    kind: reference
    note: "What a global is at runtime, the thing that `declare const` describes without creating it. Globals that a bundler or a script tag adds are the usual reason for an ambient declaration."
---

## A type for a value you did not define

Sometimes a value exists at runtime, but you never wrote the code that makes it. A bundler replaces `BUILD_ID` with a string at build time. A `<script>` tag loads a library that puts `$` on the window. A test runner adds a global `describe`. The code runs, but the compiler has never seen where the value comes from, so it reports an unknown name. The `declare` keyword tells the compiler about it.

`declare` introduces an *ambient declaration*, the type of a value that exists elsewhere. Write two declarations and some uses, and then compile and look at the output:

```console runnable
$ mkdir -p ~/lab/declaration-files/declare

$ cd ~/lab/declaration-files/declare

$ cat > app.ts <<'EOF'
declare const BUILD_ID: string
declare function track(event: string): void

console.log("build", BUILD_ID)
track("start")
EOF

$ tsc app.ts

$ cat app.js
"use strict";
console.log("build", BUILD_ID);
track("start");
```

Read the emitted `app.js` closely. The two `declare` lines are gone, with no `const BUILD_ID` and no `function track` in the output. Only the two uses are left. `declare` gives the compiler a type and gives the runtime nothing. The compiler now knows that `BUILD_ID` is a `string` and that `track` takes a `string`, so your calls type-check. The declaration itself emits nothing, like a line in a `.d.ts`. The `"use strict";` line comes from `tsc`, which adds it to a file that has no `import` or `export`.

## A promise and not a definition

An ambient declaration is a promise. You tell the compiler that the value is there and ask it to trust you. If the promise is broken, nothing warns you at compile time, and the code fails at runtime. The declaration is only as good as the thing that provides the value.

First see what happens with no declaration at all. Use `BUILD_ID` with nothing to introduce it:

```console runnable
$ cat > nodecl.ts <<'EOF'
console.log("build", BUILD_ID)
EOF

$ tsc --noEmit nodecl.ts
nodecl.ts(1,22): error TS2304: Cannot find name 'BUILD_ID'.
```

Without a declaration, the compiler has never heard of `BUILD_ID`, so it reports `TS2304`. The position `(1,22)` is line 1, column 22, where the name starts. The `declare` line turns that error into a known name with a type.

Now keep the other side of the promise. Here a small preload supplies the declared global by setting it on `globalThis` before the program runs:

```console runnable
$ cat > setup.js <<'EOF'
globalThis.APP_NAME = "palette"
EOF

$ cat > greet.ts <<'EOF'
declare const APP_NAME: string
console.log("hello from " + APP_NAME)
EOF

$ tsc greet.ts

$ node -r ./setup.js greet.js
hello from palette
```

It prints `hello from palette`. The `declare const APP_NAME` line made the compiler accept the name. `setup.js`, which `node -r` loads before `greet.js`, put the real value on the global object at runtime. The declaration described the value, and a separate piece of code provided it. Every ambient declaration needs both halves. Without `setup.js`, the file compiles the same way, and `node greet.js` then throws `ReferenceError: APP_NAME is not defined`. `declare` gives you the type check, never the value itself.

```quiz
id: decl-promise
question: "You write `declare const API_URL: string` and use it, with nothing else providing `API_URL` at runtime. What happens?"
options:
  - text: "It compiles and then throws `API_URL is not defined` at runtime, because `declare` promises that the value exists but does not create it"
    correct: true
  - "The compiler reports an error, because it checks that every declared value is defined"
  - "`API_URL` holds an empty string, because a declared `string` starts empty"
  - "`tsc` writes `const API_URL = \"\"` into the output, because every declaration needs a value"
explain: "`declare` is a compile-time promise with no runtime effect. If nothing provides the value, the program type-checks and then crashes when it runs. Keeping the promise is your job."
```

## Declaring the different kinds

`declare` works in front of any declaration of a value, and the output is always the same. The declaration disappears, and the uses stay. These are the common forms:

```ts
declare const VERSION: string
declare let counter: number
declare function log(msg: string): void
declare class Widget {
  id: number
  render(): string
}
```

Each one describes a runtime value without defining it, here a constant, a variable that can change, a function and a class that you can construct with `new`. A `declare class` is the type of a constructor that exists elsewhere, so its methods have no bodies, like a class in a `.d.ts`. You use these forms when something outside your TypeScript provides the value, such as a global script, the host environment or a build step. Collected in a `.d.ts`, the same declarations describe a whole untyped library. The ambient-modules lesson, next, starts on that, and [[typing-an-untyped-library]] covers the rest.

```quiz
id: decl-emit
question: "What does a `declare function parse(s: string): object` line emit when compiled?"
options:
  - text: "Nothing, because an ambient declaration emits no runtime code and only the uses of `parse` appear in the output"
    correct: true
  - "An empty function `function parse(s) {}`, because every declared function needs a body at runtime"
  - "A function that throws `not implemented`, because the body is missing"
  - "A re-export of `parse`, because `declare` points at another module"
explain: "Like every ambient declaration, `declare function` gives the compiler only a type and emits no JavaScript. Something else has to provide the function at runtime. The declaration only lets your calls type-check."
```

```mistakes
- **Thinking that `declare` creates the value.** It only describes the value. Something else, such as a script, a bundler or the host, has to provide it at runtime, or the program crashes.
- **Putting a body on a `declare function` or on a method of a `declare class`.** Ambient declarations have only signatures. A body gives `TS1183: An implementation cannot be declared in ambient contexts`.
- **Using `declare` for a value that you could write yourself.** If you own the code, define the value normally and let the compiler infer its type. `declare` is for values defined outside your TypeScript.
- **Forgetting the runtime half.** A declaration with nothing to provide the value type-checks and then throws. The `declare` line and the real value are a pair.
```

## Practice

```task
id: decl-ambient-emits-nothing
title: Show that an ambient declaration emits no code
goal: |
  Work in `~/lab/declaration-files/declare`. Write `flags.ts` with two lines, in this order:

  - `declare const DEBUG: boolean`
  - `if (DEBUG) console.log("debug on")`

  Compile it with `tsc flags.ts`. One check confirms that `flags.js` contains `if (DEBUG)`. A second check prints `erased` only if `flags.js` has no `const DEBUG`, and its output must be exactly:

  ```
  erased
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-files/declare
hints:
  - 'The first line is `declare const DEBUG: boolean`, with no value assigned.'
  - 'Compile with `tsc flags.ts`, and then read `flags.js`.'
  - 'The output has the `if (DEBUG)` line but no `const DEBUG` line.'
checks:
  - name: The use survives in the emit
    run: cd /home/learner/lab/declaration-files/declare && tsc flags.ts && grep -q 'if (DEBUG)' flags.js && echo use-ok
    expect: use-ok
  - name: The declaration is erased from the emit
    run: cd /home/learner/lab/declaration-files/declare && test "$(grep -c 'const DEBUG' flags.js)" = "0" && echo erased
    expect: erased
solution: |
  cd ~/lab/declaration-files/declare
  cat > flags.ts <<'EOF'
  declare const DEBUG: boolean
  if (DEBUG) console.log("debug on")
  EOF
  tsc flags.ts
  cat flags.js
```

```task
id: decl-provide-global
title: Declare a global and provide it at runtime
goal: |
  Work in `~/lab/declaration-files/declare`. Write two files:

  - `boot.js`, plain JavaScript that sets `globalThis.REGION = "eu-west"`.
  - `region.ts`, which declares `declare const REGION: string` and prints `region: ` followed by `REGION`, with a template literal.

  Compile `region.ts` with `tsc region.ts`. A second check looks for `declare const REGION: string` in `region.ts`. The output of `node -r ./boot.js region.js` must be exactly:

  ```
  region: eu-west
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-files/declare
hints:
  - '`boot.js` is one line of plain JavaScript, `globalThis.REGION = "eu-west"`.'
  - '`region.ts` only declares the type, with `declare const REGION: string`.'
  - 'Load the provider first with `node -r ./boot.js region.js`.'
checks:
  - name: The declared global resolves from the preload
    run: cd /home/learner/lab/declaration-files/declare && tsc region.ts && node -r ./boot.js region.js
    expect: 'region: eu-west'
  - name: The file declares REGION with declare const
    run: 'cd /home/learner/lab/declaration-files/declare && grep -q ''declare const REGION: string'' region.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/declaration-files/declare
  cat > boot.js <<'EOF'
  globalThis.REGION = "eu-west"
  EOF
  cat > region.ts <<'EOF'
  declare const REGION: string
  console.log(`region: ${REGION}`)
  EOF
  tsc region.ts
  node -r ./boot.js region.js
```
