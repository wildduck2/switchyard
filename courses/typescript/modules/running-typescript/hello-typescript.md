---
id: hello-typescript
title: Hello, TypeScript
summary: "Confirm the toolchain is there, write a short program with a type on it, and compile it to JavaScript with tsc. Then read the JavaScript that came out, run it with node, and watch the compiler catch a mistake and still write the file."
minutes: 25
objectives:
  - Check that node and tsc are installed and read what each version string means
  - Compile a .ts file to .js with tsc and run the result with node
  - Explain that tsc's job is to check types and emit JavaScript, two separate things
  - Trigger a type error and read its file, line, code and message
  - Know that tsc emits JavaScript even when type-checking fails, and why
  - Recognize a clash with a browser global such as `name`, and why a file without imports can have one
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

TypeScript is a language that compiles to JavaScript. You write `.ts` files, a compiler called `tsc` reads them, reports anything that does not add up, and writes `.js` files for a JavaScript runtime (here, Node.js) to run. The types are checked and then erased, so what finally runs is always JavaScript.

The sandbox already has the whole toolchain. Check that these three commands answer, because every later lesson relies on them:

```console runnable
$ node --version
v24.22.2

$ npm --version
11.19.1

$ tsc --version
Version 7.0.2
```

`node` is the runtime: a JavaScript engine (V8, the same one in Chrome) wrapped in a standard library for files, networking and processes. `npm` is the package manager that came with it, and it is how `tsc` was installed. `tsc` is the TypeScript compiler, and `Version 7.0.2` is the release this course is built on. It belongs to TypeScript 7, whose compiler was rewritten in Go and runs several times faster than the JavaScript-based compilers before it. The language it checks is the same.

Each version string tells you something. `v24.22.2` is Node's, in the usual `major.minor.patch` shape. Its major version, 24, is even, and Node gives long-term support only to even-numbered lines. `11.19.1` is npm's, which has its own release schedule. `Version 7.0.2` is the compiler's. If any of the three fails with *command not found*, the sandbox has not finished installing its tools. Wait a moment and try again.

## A program with a type on it

Make a directory to work in and write one file. The `.ts` extension marks a file as TypeScript:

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

The file has two lines. `const user: string = "Ada"` declares a constant named `user` and annotates it with a type. The `: string` says this name holds a string and nothing else. ``console.log(`Hello, ${user}!`)`` prints a line, building the string with a template literal (backticks, with `${...}` for the value to drop in). The `: string` is the only part that is not plain JavaScript. Everything else would run in a browser unchanged.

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

Three things changed from the source. The `: string` is gone: types are checked at compile time and then erased, so they never reach the runtime. A `"use strict";` line was added at the top. It opts the file into JavaScript's stricter rules, such as refusing to assign to an undeclared variable, and tsc adds it to emitted files by default. Semicolons were added at the ends of statements. Everything else, the `const`, the template literal and the structure, is untouched, because the runtime already understands it.

Run the JavaScript with node:

```console runnable
$ node hello.js
Hello, Ada!
```

So the loop is: write `.ts`, compile with `tsc`, run the `.js` with `node`. The next lesson looks at the compiler and the runtime separately, and at why it helps to keep them apart.

```quiz
id: hello-what-tsc-does
question: After `tsc hello.ts` succeeds, what has `tsc` produced?
options:
  - A running program
  - text: A JavaScript file, hello.js, with the types erased
    correct: true
  - A compiled binary that node loads
  - Nothing; tsc only checks the file
explain: "`tsc` is a source-to-source compiler. It reads TypeScript and writes JavaScript, here `hello.js` beside the source, with the type annotations removed. Running that file is a separate step, done by node. tsc never produces a binary, and what runs is ordinary JavaScript text."
```

## The first type error

The compiler holds you to an annotation like `: string`. Write a file that breaks one and compile it:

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

You will read messages like this one constantly, so take it apart. It has four parts. `count.ts(2,1)` is the location: file `count.ts`, line 2, column 1, the start of `count = "three"`. `error TS2322` is the kind of error. `TS2322` is the code for *not assignable*, and codes stay the same from version to version even when the wording changes, so the code is what you search for. `Type 'string' is not assignable to type 'number'` is the explanation: you declared `count` a `number`, and `"three"` is a `string`, so the assignment is refused. Last, `exit status 2` is what the shell saw. A non-zero status is how a build script or CI job learns that the compile failed. `$?` is the shell's variable for the last command's exit status.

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

`tsc` wrote `count.js` even though the type check failed. Many people expect the opposite. By default, type errors do not stop the compiler from writing output. TypeScript treats the type system as advice: `count = "three"` is valid JavaScript and will run, so the compiler reports the error and emits the file anyway. The `noEmitOnError` option makes errors block the output. Real projects turn it on, and [[tsconfig-in-depth]] covers it. Most of the time you will not run `tsc` to emit at all, only to check, and the next lessons show both uses. For now, remember that an error in the terminal does not mean no file came out.

```quiz
id: hello-emit-on-error
question: "`tsc count.ts` prints `error TS2322` and exits with status 2. What is in the directory afterward?"
options:
  - "Only count.ts; the error stopped the compile"
  - text: "Both count.ts and count.js; tsc emits JavaScript even when the type check fails"
    correct: true
  - "count.ts and an empty count.js"
  - "count.ts and a count.js.error file"
explain: "By default tsc keeps type-checking and emitting apart. It reports the error, and it still writes the JavaScript, because the code is valid JavaScript whatever its types say. The `noEmitOnError` compiler option changes this, and most projects set it. The non-zero exit status is how automation notices the failure even though a file was written."
```

## Why a type caught this and JavaScript would not

Run the broken output anyway, to see what the type was protecting you from:

```console runnable
$ node count.js
three
```

JavaScript did what the code said. It put the string `"three"` into `count` and printed it, with no error. In plain JavaScript a variable has no fixed type, so assigning a string to a variable that held a number is allowed. A bug like this shows up only later, when something does arithmetic on `count`, gets `NaN`, and you spend an afternoon finding where a number turned into text. The `: number` annotation moved that discovery from run time, far from the cause, to compile time, at the exact line. Catching mistakes where they are made is the reason TypeScript exists.

## A name that is already taken

One name is best avoided for a first variable, and the way it fails shows what `tsc` checks a file against. Call the constant `name` and compile:

```console runnable
$ cat > taken.ts <<'EOF'
const name: string = "Ada"
console.log(`Hi, ${name}!`)
EOF

$ tsc taken.ts
taken.ts:1:7 - error TS2451: Cannot redeclare block-scoped variable 'name'.

1 const name: string = "Ada"
        ~~~~

  ../../../../../usr/local/lib/node_modules/typescript/node_modules/@typescript/typescript-linux-x64/lib/lib.dom.d.ts:43468:15 - 'name' was also declared here.
    43468 declare const name: void;
                        ~~~~

../../../../../usr/local/lib/node_modules/typescript/node_modules/@typescript/typescript-linux-x64/lib/lib.dom.d.ts:43468:15 - error TS2451: Cannot redeclare block-scoped variable 'name'.

43468 declare const name: void;
                    ~~~~

  taken.ts:1:7 - 'name' was also declared here.
    1 const name: string = "Ada"
            ~~~~


Found 2 errors in 2 files.

Errors  Files
     1  taken.ts:1
     1  ../../../../../usr/local/lib/node_modules/typescript/node_modules/@typescript/typescript-linux-x64/lib/lib.dom.d.ts:43468
```

This is the long form `tsc` prints into a terminal. Each error names its place as `file:line:column`, quotes the line, and underlines the culprit with `~~~~`. An indented line under it points at a second place involved in the same error, and the table at the end counts errors per file. The one-line form earlier in this lesson, `count.ts(2,1): error TS2322: ...`, is the same report as `tsc` writes it into a pipe or a file, and most errors in this course are shown that way. `tsc --pretty false taken.ts` asks for the one-line form in a terminal too:

```console runnable
$ tsc --pretty false taken.ts
taken.ts(1,7): error TS2451: Cannot redeclare block-scoped variable 'name'.
../../../../../usr/local/lib/node_modules/typescript/node_modules/@typescript/typescript-linux-x64/lib/lib.dom.d.ts(43468,15): error TS2451: Cannot redeclare block-scoped variable 'name'.
```

Both forms report the same clash, twice. `TS2451` is *Cannot redeclare block-scoped variable*: a `const` or `let` declared a second time in the same scope. The first error points at your `name`, line 1, column 7. The second place is line 43468 of `lib.dom.d.ts`, a file inside the TypeScript install that describes the globals a browser page has. A browser window has a `name` property, which a page can read as a plain global `name`. That file declares it with the type `void`, so that using it by accident is an error. The second error is the same clash reported from the library's side, which is why one mistake counts as 2 errors in 2 files. The path starts with `../../../../../` only because `tsc` writes it relative to the folder you ran it in.

Why does your file share a scope with the browser's globals at all? A `.ts` file with no `import` and no `export` is a *script*, and every name declared at the top of a script is global, in the same namespace as those built-in declarations. `tsc` given just a file name checks it against the browser's globals as well as JavaScript's own, so `name`, `status`, `top`, `length`, `event` and a few dozen other ordinary words are already taken. [[ambient-and-global-types]] comes back to scripts and the global scope, and the ways out of it. For a first program, the way out is another name:

```console runnable
$ cat > taken.ts <<'EOF'
const learner: string = "Ada"
console.log(`Hi, ${learner}!`)
EOF

$ tsc taken.ts

$ node taken.js
Hi, Ada!
```

No output from `tsc` means no errors: it wrote `taken.js` and had nothing to report.

```mistakes
- **Thinking a type error stopped the build.** By default `tsc` still writes the `.js`. The non-zero exit status is the signal to trust. A file on disk is not a sign of success. Turn on `noEmitOnError` when you want errors to block output.
- **Looking for the types in the output.** They are gone on purpose. `: string` and `: number` exist only while the compiler runs. The emitted JavaScript has no trace of them.
- **Editing the source and running stale output.** `node hello.js` runs the compiled output, not `hello.ts`. After changing the `.ts`, compile again before you run, or node runs the old JavaScript. The next lesson shows how to run a `.ts` file directly.
- **Reading only the message and not the code.** `TS2322` is stable and searchable, while the English wording changes between releases. When you look an error up, look up the code.
- **Calling a top-level constant `name`.** In a file with no `import` or `export` it clashes with the browser's global `name`, and `tsc` reports `TS2451` against `lib.dom.d.ts`, a file you never wrote. Pick another name, such as `learner`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task stands on its own.

```task
id: hello-compile-and-run
title: Compile and run a greeting
goal: |
  Work in `~/lab/running-typescript/hello-typescript`.

  Write a file `greet.ts` that declares a `const learner` annotated as a `string`, set to your own choice of name, and then prints exactly `Hi, <name>, welcome to TypeScript.` using a template literal, with your name in place of `<name>`.

  Compile it with `tsc` so that `greet.js` appears beside it with no errors, then run `greet.js` with node.
setup: |
  mkdir -p /home/learner/lab/running-typescript/hello-typescript
hints:
  - 'A template literal uses backticks and `${learner}` to drop the value in: `` `Hi, ${learner}, welcome to TypeScript.` ``.'
  - 'If `tsc` reports `TS2451` for `name`, the constant is clashing with the browser global of that name; call it `learner`, as the section on a name that is already taken shows.'
  - '`tsc greet.ts` writes `greet.js`; there is no separate step to ask for output.'
  - 'Run the compiled file, not the source: `node greet.js`.'
checks:
  - name: greet.ts annotates learner as a string
    run: cd /home/learner/lab/running-typescript/hello-typescript && grep -Eq 'const[[:space:]]+learner[[:space:]]*:[[:space:]]*string' greet.ts && echo ok
    expect: ok
  - name: greet.ts compiles with no errors
    run: cd /home/learner/lab/running-typescript/hello-typescript && tsc --noEmit --pretty false greet.ts && echo ok
    expect: ok
  - name: greet.js was produced by the compiler
    run: cd /home/learner/lab/running-typescript/hello-typescript && test -f greet.js && echo ok
    expect: ok
  - name: Running greet.js prints "Hi, <name>, welcome to TypeScript." exactly, period included
    run: cd /home/learner/lab/running-typescript/hello-typescript && node greet.js
    match: '^Hi, .+, welcome to TypeScript\.$'
solution: |
  cd ~/lab/running-typescript/hello-typescript
  cat > greet.ts <<'EOF'
  const learner: string = "Ada"
  console.log(`Hi, ${learner}, welcome to TypeScript.`)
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
  - name: The error comes from wrong.ts as it is now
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
