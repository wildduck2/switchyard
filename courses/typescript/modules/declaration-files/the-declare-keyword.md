---
id: the-declare-keyword
title: "The declare keyword"
summary: "The `declare` keyword introduces an ambient declaration: it tells the compiler a value exists and gives its type, but emits no code to create it — the value is promised to come from somewhere the compiler cannot see, like a script tag, a build-time constant, or a runtime injected global. This lesson declares an ambient `const` and `function`, proves they vanish from the emitted JavaScript, shows the `TS2304` you get without them, and runs a program whose declared global is supplied by a preload."
minutes: 25
objectives:
  - "Introduce an existing value's type with `declare`"
  - "Confirm an ambient declaration emits no runtime code"
  - "See the `TS2304` that appears when a global is used without a declaration"
  - "Understand `declare` as a promise you are responsible for keeping"
  - "Declare the common kinds: `const`, `function`, `class`"
sources:
  - title: "TypeScript Handbook: declare and ambient declarations"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/by-example.html#global-variables
  - title: "TypeScript Handbook: Modules — ambient"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#ambient-modules
  - title: "MDN: globalThis"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/globalThis
resources:
  - title: "TypeScript Handbook: Declaration Files by Example"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/by-example.html
    kind: docs
    note: "A catalogue of `declare` forms — global variables, functions, objects with properties, classes. The reference to reach for when you need to describe a specific runtime shape."
  - title: "MDN: Global object"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Global_object
    kind: reference
    note: "What a global actually is at runtime — the thing `declare const` describes without creating. Globals injected by a bundler or a script tag are the usual reason to reach for an ambient declaration."
---

## A type for a value you did not define

Sometimes a value exists at runtime but *you* never wrote the code that makes it. A bundler replaces `BUILD_ID` with a string at build time. A `<script>` tag loads a library that puts `$` on the window. A test runner injects a global `describe`. The code runs fine — but the compiler has never seen where that value comes from, so it refuses to type it. The `declare` keyword is how you tell it.

`declare` introduces an **ambient** declaration: the type of a value that exists elsewhere. Write the declarations and some uses, then compile and look at what came out:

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

Read the emitted `app.js` closely. The two `declare` lines are **gone** — there is no `const BUILD_ID` and no `function track` in the output. Only the two *uses* survived. That is the defining behavior of `declare`: it contributes a type to the compiler and nothing to the runtime. The compiler now knows `BUILD_ID` is a `string` and `track` takes a `string`, so your calls type-check, but the declaration itself emits nothing — exactly like a line in a `.d.ts`.

## A promise, not a definition

An ambient declaration is a *promise*: you are telling the compiler "trust me, this value is there." Break the promise and nothing warns you at compile time — the code just fails at runtime. So the declaration is only as good as the thing that actually provides the value.

First see what happens with no declaration at all. Use `BUILD_ID` with nothing to introduce it:

```console runnable
$ cat > nodecl.ts <<'EOF'
console.log("build", BUILD_ID)
EOF

$ tsc --noEmit nodecl.ts
nodecl.ts(1,22): error TS2304: Cannot find name 'BUILD_ID'.
```

`TS2304: Cannot find name 'BUILD_ID'` — without a declaration, the compiler has never heard of it. The `declare` line is what turns that error into a known, typed name.

Now keep the other side of the promise. Here a declared global is actually supplied — by a small preload that sets it on `globalThis` before the program runs:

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

It prints `hello from palette`. The `declare const APP_NAME` made the compiler accept the name; `setup.js`, loaded with `node -r` before `greet.js`, is what put the real value on the global object at runtime. The declaration described the value, and a separate piece of code provided it — the two halves an ambient declaration always implies. If `setup.js` were missing, this would compile just the same and then throw `APP_NAME is not defined` when run. `declare` buys you type-checking, never the value itself.

```quiz
id: decl-promise
question: "You write `declare const API_URL: string` and use it, with nothing else providing `API_URL` at runtime. What happens?"
options:
  - text: "It compiles cleanly, then throws `API_URL is not defined` at runtime — `declare` promises the value exists but does not create it"
    correct: true
  - "The compiler errors because the value is never defined"
  - "`API_URL` defaults to an empty string"
  - "`tsc` creates `const API_URL = \"\"` in the output"
explain: "`declare` is a compile-time promise with no runtime effect. If nothing actually provides the value, the program type-checks and then crashes when it runs. Keeping the promise is your responsibility."
```

## Declaring the different kinds

`declare` works in front of any value-level declaration, and the emit behavior is always the same — the declaration vanishes, the uses remain. The common forms:

```console
declare const VERSION: string
declare let counter: number
declare function log(msg: string): void
declare class Widget {
  id: number
  render(): string
}
```

Each describes a runtime value without defining it: a constant, a mutable variable, a function, a class you can `new`. A `declare class` is the type of a constructor that exists elsewhere — it has no bodies, just like a class in a `.d.ts`. You reach for these when a value is injected by something outside your TypeScript: a global script, a host environment, a build step. Grouped together in a `.d.ts`, these same declarations become the file that describes a whole untyped library — which is the next two lessons.

```quiz
id: decl-emit
question: "What does a `declare function parse(s: string): object` line emit when compiled?"
options:
  - text: "Nothing — ambient declarations emit no runtime code; only uses of `parse` appear in the output"
    correct: true
  - "An empty function `function parse(s) {}`"
  - "A function that throws `not implemented`"
  - "A re-export of `parse`"
explain: "Like every ambient declaration, `declare function` contributes only a type. It emits no JavaScript. The function must be provided by something else at runtime; the declaration just lets your calls type-check."
```

```mistakes
- **Thinking `declare` creates the value.** It only describes it. Something else — a script, a bundler, a host — must actually provide it at runtime, or the program crashes.
- **Putting a body on a `declare function` or `declare class`.** Ambient declarations have signatures only. A body is an error.
- **Reaching for `declare` when you could just write the value.** If you own the code, define it normally and let the compiler infer. `declare` is for values defined *outside* your TypeScript.
- **Forgetting the runtime half.** A declaration with nothing providing the value type-checks and then throws. The `declare` and the real value are a pair.
```

## Practice

```task
id: decl-ambient-emits-nothing
title: Show an ambient declaration emits no code
goal: |
  Work in `~/lab/declaration-files/declare`. Write `flags.ts` with `declare const DEBUG: boolean` followed by `if (DEBUG) console.log("debug on")`. Compile it and confirm the emitted `flags.js` contains the `if` but no declaration of `DEBUG`.

  A check that the declaration vanished should print:

  ```
  erased
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-files/declare
hints:
  - 'The first line is `declare const DEBUG: boolean` — no value assigned.'
  - 'Compile with `tsc flags.ts`, then read `flags.js`.'
  - 'The output has the `if (DEBUG)` but no `const DEBUG` line.'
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
  Still in `~/lab/declaration-files/declare`, write `boot.js` that sets `globalThis.REGION = "eu-west"`, and `region.ts` that declares `declare const REGION: string` and prints `` `region: ${REGION}` ``. Compile `region.ts`, then run it with the preload so the declared global resolves.

  Running `node -r ./boot.js region.js` must print exactly:

  ```
  region: eu-west
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-files/declare
hints:
  - '`boot.js` is plain JavaScript: `globalThis.REGION = "eu-west"`.'
  - '`region.ts` only declares the type: `declare const REGION: string`.'
  - 'Preload the provider with `node -r ./boot.js region.js`.'
checks:
  - name: The declared global resolves from the preload
    run: cd /home/learner/lab/declaration-files/declare && tsc region.ts && node -r ./boot.js region.js
    expect: 'region: eu-west'
  - name: region.ts only declares REGION, never assigns it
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
