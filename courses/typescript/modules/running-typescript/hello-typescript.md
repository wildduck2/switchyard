---
id: hello-typescript
title: Hello, TypeScript
summary: "Confirm the toolchain is there, write a one-line program with a type on it, and compile it to JavaScript with tsc. Then read the JavaScript that came out, run it with node, and see the compiler catch a mistake the moment you make one — while still writing the file anyway, which is the first surprising thing about how tsc works."
minutes: 25
objectives:
  - Check that node and tsc are installed and read what each version string means
  - Compile a .ts file to .js with tsc and run the result with node
  - Explain that tsc's job is to check types and emit JavaScript, two separate things
  - Trigger a type error and read its file, line, code and message
  - Know that tsc emits JavaScript even when type-checking fails, and why
sources:
  - title: "TypeScript Handbook: TypeScript for the New Programmer"
    url: https://www.typescriptlang.org/docs/handbook/typescript-from-scratch.html
  - title: "TypeScript Handbook: The Basics"
    url: https://www.typescriptlang.org/docs/handbook/2/basic-types.html
  - title: "tsc, the TypeScript compiler"
    url: https://www.typescriptlang.org/docs/handbook/compiler-options.html
resources:
  - title: "Download TypeScript"
    url: https://www.typescriptlang.org/download/
    kind: docs
    note: "The official ways to install the compiler, and what each one gives you. The sandbox has done this for you with npm."
  - title: "The TypeScript Playground"
    url: https://www.typescriptlang.org/play
    kind: tool
    note: "tsc in the browser, with the emitted JavaScript and the inferred types side by side. The fastest way to try a snippet without touching a file."
---

## What is already installed

TypeScript is a language that compiles to JavaScript. You write `.ts` files, a compiler called `tsc` reads them, reports anything that does not add up, and writes out `.js` files that a JavaScript runtime — here, Node.js — actually runs. Nothing runs TypeScript directly in production: the types are checked and then erased, and JavaScript is what executes.

This sandbox already has the whole toolchain. Confirm it, because every later lesson assumes these three commands answer:

```console runnable
$ node --version
v24.22.2

$ npm --version
11.19.1

$ tsc --version
Version 7.0.2
```

`node` is the runtime: a JavaScript engine (V8, the same one in Chrome) wrapped in a standard library for files, networking and processes. `npm` is the package manager that came with it, and it is how `tsc` was installed. `tsc` is the TypeScript compiler itself, and `Version 7.0.2` is the one this course is built on — the first release of TypeScript 7, whose compiler was rewritten in Go and is several times faster than the 5.x line, though the language it checks is the same.

The version strings are worth reading once. **`v24.22.2`** is Node's, in the usual `major.minor.patch` shape: major 24 is an even number, which is how Node marks a long-term-support line. **`11.19.1`** is npm's, versioned on its own schedule. **`Version 7.0.2`** is the compiler's. If any of these fails with *command not found*, the sandbox has not finished installing its tools; wait a moment and try again.

## A program with a type on it

Make a directory to work in and write one file. The `.ts` extension is what marks a file as TypeScript:

```console runnable
$ mkdir -p ~/lab/running-typescript/hello-typescript

$ cd ~/lab/running-typescript/hello-typescript

$ cat > hello.ts <<'EOF'
const user: string = "Ada"
console.log(`Hello, ${user}!`)
EOF

$ cat hello.ts
const user: string = "Ada"
console.log(`Hello, ${user}!`)
```

Two lines. `const user: string = "Ada"` declares a constant named `user` and annotates it with a type: the `: string` says this name holds a string, and nothing else. `console.log(`Hello, ${user}!`)` prints a line, building the string with a template literal — backticks, with `${...}` for the value to drop in. The `: string` is the only part that is not also plain JavaScript; everything else would run in a browser unchanged.

Now compile it. `tsc` with a filename reads that file and writes a `.js` beside it:

```console runnable
$ tsc hello.ts

$ ls
hello.js  hello.ts
```

`tsc` printed nothing, which is the compiler's way of saying it found no problems. There are now two files: the `hello.ts` you wrote and a `hello.js` the compiler produced. Look at what it produced:

```console runnable
$ cat hello.js
"use strict";
const user = "Ada";
console.log(`Hello, ${user}!`);
```

This is the JavaScript. Three things changed from the source. The `: string` **is gone** — types are a compile-time idea, checked and then erased, so they never reach the runtime. A `"use strict";` line **was added** at the top, which opts the file into JavaScript's stricter rules for things like undeclared variables; tsc adds it to emitted files by default. And **semicolons** were added at the ends of statements. The `const`, the template literal and the structure are otherwise untouched, because the runtime already understands them.

Run the JavaScript with node:

```console runnable
$ node hello.js
Hello, Ada!
```

That is the whole loop: write `.ts`, compile with `tsc`, run the `.js` with `node`. The next lesson pulls the two halves apart and shows why keeping them separate matters.

```quiz
id: hello-what-tsc-does
question: After `tsc hello.ts` succeeds, what has `tsc` produced?
options:
  - A running program
  - text: A JavaScript file, hello.js, with the types erased
    correct: true
  - A compiled binary that node loads
  - Nothing; tsc only checks the file
explain: "`tsc` is a source-to-source compiler: TypeScript in, JavaScript out. It writes `hello.js` beside the source, with the type annotations removed. Running that output is a separate step, done by node. tsc never produces a binary — the thing that runs is ordinary JavaScript text."
```

## The first type error

The point of the `: string` annotation is that the compiler will hold you to it. Add a line that breaks the promise and compile again:

```console runnable
$ cat > count.ts <<'EOF'
let count: number = 3
count = "three"
console.log(count)
EOF

$ tsc count.ts
count.ts(2,1): error TS2322: Type 'string' is not assignable to type 'number'.

$ echo "exit status $?"
exit status 2
```

This is a type error, and reading it is a skill you will use constantly. The message has four parts. **`count.ts(2,1)`** is the location: file `count.ts`, line 2, column 1 — the start of `count = "three"`. **`error TS2322`** is the kind: `TS2322` is the stable code for *not assignable*, the same across every version, so you can search for it and it never changes even as the wording does. **`Type 'string' is not assignable to type 'number'`** is the explanation: you declared `count` a `number`, and `"three"` is a `string`, so the assignment is refused. And **`exit status 2`** is what the shell saw: a non-zero status, which is how a build script or CI job learns the compile failed. `$?` is the shell's variable for the last command's exit status.

Here is the surprising part. Look at whether a `.js` file was written anyway:

```console runnable
$ ls
count.js  count.ts  hello.js  hello.ts

$ cat count.js
"use strict";
let count = 3;
count = "three";
console.log(count);
```

**`tsc` emitted `count.js` even though the type check failed.** This catches everyone once. By default, type errors do not stop the compiler from writing output — TypeScript's view is that the type system is advisory, and the underlying JavaScript (`count = "three"`) is perfectly valid code that will run. The error is a warning to *you*, not a veto on the build. You can make errors stop emit with the `noEmitOnError` option, which real projects turn on and which [[tsconfig-in-depth]] covers; and most of the time you will not run `tsc` to emit at all, but to *check*, with the output thrown away. The next lessons get to both. For now the lesson is just: a red error in the terminal does not mean no file came out.

```quiz
id: hello-emit-on-error
question: "`tsc count.ts` prints `error TS2322` and exits with status 2. What is in the directory afterward?"
options:
  - "Only count.ts; the error stopped the compile"
  - text: "Both count.ts and count.js; tsc emits JavaScript even when the type check fails"
    correct: true
  - "count.ts and an empty count.js"
  - "count.ts and a count.js.error file"
explain: "By default tsc separates type-checking from emit: it reports the error for you to see, but still writes the JavaScript, because the code is runnable JavaScript regardless of the type mismatch. The `noEmitOnError` compiler option changes this, and most projects set it. The non-zero exit status is how automation notices the failure even though a file was written."
```

## Why a type caught this and JavaScript would not

Run the broken output anyway, to see what the type was protecting you from:

```console runnable
$ node count.js
three
```

JavaScript did exactly what the code said: it put the string `"three"` into `count` and printed it. No error, no complaint. In plain JavaScript a variable has no fixed type, so reassigning a number variable to a string is allowed, and a bug like this surfaces only later — when something does arithmetic on `count`, gets `NaN`, and you spend an afternoon tracing where a number turned into text. The `: number` annotation moved that discovery from runtime, far from the cause, to compile time, at the exact line. That trade — a moment of strictness now against a mystery later — is the whole reason the language exists.

```mistakes
- **Thinking a type error stopped the build.** By default `tsc` still writes the `.js`. The non-zero exit status is the real signal; the file being present is not a sign of success. Turn on `noEmitOnError` when you want errors to block output.
- **Looking for the types in the output.** They are gone on purpose. `: string` and `: number` exist only while the compiler runs; the emitted JavaScript has no trace of them.
- **Running the `.ts` file with the wrong tool and blaming the file.** `node hello.js` runs the compiled output; the source is `hello.ts`. The next lesson shows how to run the `.ts` directly, which is different again.
- **Reading only the message and not the code.** `TS2322` is stable and searchable; the English wording changes between releases. When you look an error up, look up the code.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task stands on its own.

```task
id: hello-compile-and-run
title: Compile and run a greeting
goal: |
  Work in `~/lab/running-typescript/hello-typescript`.

  Write a file `greet.ts` that declares a `const name` annotated as a `string`, set to your own choice of name, and then prints exactly `Hi, <name>, welcome to TypeScript.` using a template literal — with your name in place of `<name>`.

  Compile it with `tsc` so that `greet.js` appears beside it, then run `greet.js` with node.
setup: |
  mkdir -p /home/learner/lab/running-typescript/hello-typescript
hints:
  - 'A template literal uses backticks and `${name}` to drop the value in: `` `Hi, ${name}, welcome to TypeScript.` ``.'
  - '`tsc greet.ts` writes `greet.js`; there is no separate step to ask for output.'
  - 'Run the compiled file, not the source: `node greet.js`.'
checks:
  - name: greet.ts annotates name as a string
    run: cd /home/learner/lab/running-typescript/hello-typescript && grep -Eq 'const[[:space:]]+name[[:space:]]*:[[:space:]]*string' greet.ts && echo ok
    expect: ok
  - name: greet.js was produced by the compiler
    run: cd /home/learner/lab/running-typescript/hello-typescript && test -f greet.js && echo ok
    expect: ok
  - name: Running it prints the welcome line in the right shape
    run: cd /home/learner/lab/running-typescript/hello-typescript && node greet.js
    match: '^Hi, .+, welcome to TypeScript\.$'
solution: |
  cd ~/lab/running-typescript/hello-typescript
  cat > greet.ts <<'EOF'
  const name: string = "Ada"
  console.log(`Hi, ${name}, welcome to TypeScript.`)
  EOF
  tsc greet.ts
  node greet.js
```

```task
id: hello-make-an-error
title: Make the compiler object
goal: |
  Still in `~/lab/running-typescript/hello-typescript`, write a file `wrong.ts` that declares a `const total` annotated as a `number` but assigns it a string value, so that compiling it reports error `TS2322`.

  Capture the compiler's message into a file `error.txt` by redirecting `tsc`'s output, so that `error.txt` contains the `TS2322` line. (Hint: `tsc wrong.ts > error.txt` sends tsc's report to the file.)
setup: |
  mkdir -p /home/learner/lab/running-typescript/hello-typescript
hints:
  - 'A string assigned to a number-typed const is enough: `const total: number = "lots"`.'
  - 'tsc prints its diagnostics on standard output, so redirect with `>`: `tsc wrong.ts > error.txt`.'
  - 'You only need the error recorded; whether a wrong.js was written does not matter.'
checks:
  - name: wrong.ts declares total as a number
    run: cd /home/learner/lab/running-typescript/hello-typescript && grep -Eq 'const[[:space:]]+total[[:space:]]*:[[:space:]]*number' wrong.ts && echo ok
    expect: ok
  - name: error.txt captured a TS2322 not-assignable error
    run: cd /home/learner/lab/running-typescript/hello-typescript && grep -q 'TS2322' error.txt && grep -q 'not assignable' error.txt && echo ok
    expect: ok
  - name: The error really is this file's error, reproduced now
    run: cd /home/learner/lab/running-typescript/hello-typescript && tsc wrong.ts 2>&1 | grep -c 'error TS2322'
    expect: "1"
solution: |
  cd ~/lab/running-typescript/hello-typescript
  cat > wrong.ts <<'EOF'
  const total: number = "lots"
  console.log(total)
  EOF
  tsc wrong.ts > error.txt
  cat error.txt
```
