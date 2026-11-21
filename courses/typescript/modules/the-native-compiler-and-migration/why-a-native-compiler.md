---
id: why-a-native-compiler
title: "Why a native compiler"
summary: "For a decade, `tsc` was itself a TypeScript program that ran on Node, which made it portable but slow to start and slow on large projects. TypeScript 7 is the same compiler rewritten in Go and compiled to a native binary, and the payoff is speed. This lesson times the native `tsc` against `tsc6`, the last compiler written in JavaScript, on the same project of 400 modules, where the native one finishes in about a third of the time. Then it confirms that the rewrite changes none of the types and none of the emitted JavaScript."
minutes: 24
objectives:
  - "Explain that TypeScript 7 is the same compiler rewritten in Go"
  - "Describe why a native binary starts and checks faster than a Node program"
  - "Measure the native `tsc` against the JavaScript-based `tsc6` on one project"
  - "Confirm that the rewrite leaves the type-checking and the emitted JavaScript unchanged"
sources:
  - title: "A 10x Faster TypeScript (TypeScript Blog)"
    url: https://devblogs.microsoft.com/typescript/typescript-native-port/
  - title: "microsoft/typescript-go: the native port"
    url: https://github.com/microsoft/typescript-go
  - title: "TypeScript Handbook: Release Notes overview"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/overview.html
resources:
  - title: "A closer look at the Go port of the TypeScript compiler"
    url: https://2ality.com/2025/03/typescript-in-go.html
    kind: article
    note: "A careful walk through why the compiler was ported to Go and what native code and threads that share memory buy it. Read it after the announcement for the engineering detail behind the speed."
  - title: "TypeScript tsconfig reference"
    url: https://www.typescriptlang.org/tsconfig/
    kind: reference
    note: "Every compiler option, with a search box. The native `tsc` accepts the same options, apart from the ones that TypeScript 7 removed, so it stays your reference after the upgrade."
---

## The compiler used to be a TypeScript program

Every version of TypeScript up to 6 was written in TypeScript. The `tsc` that you ran was a large JavaScript bundle that Node loaded, parsed and ran, a program that checked your programs. That design made `tsc` run anywhere that Node runs, and it kept the compiler and the language in the same codebase. The cost was speed. Before the compiler could check a single line, it had to start a Node process, load megabytes of JavaScript and let the engine warm up. Once running, it did all of its checking on one thread.

TypeScript 7 is that same compiler rewritten in Go and compiled to a native executable. The team ported the existing code file by file instead of designing a new checker. The type system, the inference and the error messages are the ones that you already know, so the rewrite changes how fast the work runs and leaves what the work decides alone. Go gives the compiler machine code that needs no warm-up, and threads that share memory, so the work spreads across cores. The team announced it as about ten times faster.

The lab has both compilers. `tsc` is the native TypeScript 7, and `tsc6` is TypeScript 6, the last version written in JavaScript.

```console
$ tsc --version
Version 7.0.2

$ tsc6 --version
Version 6.0.3
```

Each one prints `Version` and its version number.

## Timing the two compilers on one project

Numbers beat adjectives. Build a project of 400 small modules, where each module imports the one before it, so that the checker has a real graph to walk. A short script writes them.

```console
$ mkdir -p ~/lab/native/bench/src

$ cd ~/lab/native/bench

$ cat > gen.sh <<'GEN'
printf 'export const v1 = { id: 1, label: "m1", prev: 0 }\n' > src/m1.ts
i=2
while [ $i -le 400 ]; do
  p=$((i - 1))
  cat > src/m$i.ts <<EOF
import { v$p } from "./m$p.js"

export interface Row$i { id: number; label: string; prev: number }

export const v$i: Row$i = { id: $i, label: "m$i", prev: v$p.id }

export function rows$i(ids: number[]): Row$i[] {
  return ids.map((id) => ({ id, label: "row " + id, prev: v$p.id }))
}
EOF
  i=$((i + 1))
done
GEN

$ sh gen.sh
```

These commands print nothing. The script writes `src/m1.ts` with `printf`, then loops from 2 to 400. Each pass writes one module with a heredoc, where `$i` is the number of the module and `$p` is the number of the one before it. Count the files and look at one of them.

```console
$ ls src | wc -l
400

$ cat src/m2.ts
import { v1 } from "./m1.js"

export interface Row2 { id: number; label: string; prev: number }

export const v2: Row2 = { id: 2, label: "m2", prev: v1.id }

export function rows2(ids: number[]): Row2[] {
  return ids.map((id) => ({ id, label: "row " + id, prev: v1.id }))
}
```

There are 400 files. Each module imports the value of the module before it, declares an interface and uses both, so checking a module means checking the chain that it imports. Add a config that type-checks without writing any output.

```console
$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": { "module": "esnext", "target": "es2022", "noEmit": true, "strict": true },
  "include": ["src"]
}
EOF
```

This command prints nothing. Now time a type-check with each compiler, three times in a row. The shell in the lab is zsh, and its `time` keyword runs a command and then prints how long it took. Running each compiler more than once matters, because the first run of either one may also pay to read the files from disk, and what you want to compare is the steady state.

```console
$ for r in 1 2 3; do time tsc6 -p .; done

real	0.463s
user	1.038s
sys	0.047s

real	0.472s
user	1.038s
sys	0.048s

real	0.476s
user	1.054s
sys	0.055s

$ for r in 1 2 3; do time tsc -p .; done

real	0.148s
user	0.279s
sys	0.044s

real	0.157s
user	0.304s
sys	0.043s

real	0.156s
user	0.288s
sys	0.044s
```

Neither compiler prints anything of its own, because the project has no errors. Each run gives three lines from `time`, after a blank line.

- `real` is the time on the clock from start to finish, which is the time that you wait.
- `user` is the processor time spent in the program itself. It can be larger than `real`, because the program used more than one core at once.
- `sys` is the processor time that the kernel spent for the program, such as reading files.

These numbers come from one machine, so yours differ, but the ratio stays roughly the same. The JavaScript compiler settles just under half a second, and the native one at about 0.15 seconds, which is about three times faster. On a project this small, much of the time of `tsc6` is fixed overhead that the native binary never pays, which is starting Node, loading the compiler bundle and warming up the engine. The rest is the checking itself, which native code on several cores does faster. On the large codebases that the team measured, such as the 1.5 million lines of VS Code, a type-check dropped from over a minute to under ten seconds. The exact multiple depends on the project, and the direction does not.

One smaller difference shows up in scripts. Give both compilers a file with a type error and print the exit status after each.

```console
$ mkdir -p ~/lab/native/exit

$ cd ~/lab/native/exit

$ printf 'const n: number = "five"\nconsole.log(n)\n' > bad.ts

$ tsc6 --noEmit bad.ts; echo "exit $?"
bad.ts(1,7): error TS2322: Type 'string' is not assignable to type 'number'.
exit 2

$ tsc --noEmit bad.ts; echo "exit $?"
bad.ts(1,7): error TS2322: Type 'string' is not assignable to type 'number'.
exit 1
```

Both compilers report the same error, TS2322 at line 1, column 7, where `n` is declared as a `number` but given a string. Only the exit status differs. With `--noEmit`, the native compiler exits with `1` on a type error, where TypeScript 6 exits with `2`. When a compiler still writes its output despite errors, both exit with `2`. A script that only asks whether `tsc` succeeded, such as `tsc && next`, behaves the same, but a script that compares the status to `2` needs a second look.

## The rewrite keeps the meaning

A faster compiler would be worthless if it decided types differently, and it does not. Compile one ordinary file with each compiler, and compare the emitted JavaScript byte for byte.

```console
$ mkdir -p ~/lab/native/same

$ cd ~/lab/native/same

$ cat > app.ts <<'EOF'
export function area(w: number, h: number): number {
  return w * h
}
console.log(area(3, 4))
EOF

$ tsc --outDir out7 --module esnext --target es2022 app.ts

$ tsc6 --outDir out6 --module esnext --target es2022 app.ts

$ diff out6/app.js out7/app.js && echo IDENTICAL
IDENTICAL

$ cat out7/app.js
export function area(w, h) {
    return w * h;
}
console.log(area(3, 4));
```

The two compilers print nothing, and each writes `app.js` into its own folder. `diff` prints nothing when the files match, so the `echo` runs and prints `IDENTICAL`. The emitted file has its types stripped, and both compilers added the semicolons and indented with four spaces in the same way.

The type-checking matches too. The TS2322 error above came out of both compilers with the same code, position and message, because it is the same checker underneath. So the upgrade swaps the engine and keeps the rules. The rules do move between major versions, because 7 removes some options that were deprecated for a long time, and the rest of this module covers those. They are deliberate decisions about the language, not accidents of the port.

```quiz
id: native-what-changed
question: "TypeScript 7 rewrites the compiler in Go. What does that rewrite change about how your code is checked and emitted?"
options:
  - text: "Nothing about the result, because it is the same checker and the same emit, and only the speed changes"
    correct: true
  - "The type system is simpler, because Go cannot express every check, so some programs that failed before now pass"
  - "The emitted code is now Go, because the compiler is written in Go"
  - "Types are checked more strictly, because native code catches more errors, so every project needs changes"
explain: "The Go port reimplements the existing compiler. The types that it infers and the JavaScript that it emits are unchanged. The point of the rewrite is that the same work runs natively, without the start-up and warm-up of Node, so it finishes far sooner. The changes to the language in 7, such as removed options, are deliberate, not side effects of the port."
```

```quiz
id: native-why-faster
question: "Why does the native `tsc` start and run so much faster than the JavaScript-based one?"
options:
  - text: "It skips starting Node, loading a bundle and warming up an engine, because it is native machine code, and it spreads the work across several cores"
    correct: true
  - "It skips type-checking and only emits JavaScript, because checking is optional"
  - "It caches results on disk, because the second run reuses the first"
  - "It is written in a faster dialect of JavaScript, because Go compiles to JavaScript"
explain: "A `tsc` that runs on Node must start a process, load a large JavaScript bundle and let the engine warm up before it checks anything, and then it checks on one thread. A native binary pays none of that fixed cost, and it can check in parallel. On a small project, the fixed cost is most of the difference."
```

```mistakes
- **Thinking that a faster compiler means looser checking.** It is the same checker. If 7 reports a new error, the cause is an option that 7 removed or a default that it changed, both documented, not a difference in the port. Read the error, because it names the option.
- **Measuring one cold run.** The first run of either compiler may pay to read the files from a cold disk cache. Time each compiler a few times and compare the steady state, as this lesson did.
- **Expecting the full 10x on a tiny project.** On a small project, much of the time of the old compiler is fixed start-up. The native binary gains the most where there is real work to do, in thousands of files.
- **Matching an exact exit status from `tsc`.** With `--noEmit`, the native compiler exits with `1` on a type error, where 6 exited with `2`. Scripts that test success with `tsc && next` are fine, and scripts that compare the status to `2` are not.
```

## Practice

```task
id: native-emit-identical
title: Prove the two compilers emit the same JavaScript
goal: |
  Work in `~/lab/native/emit`, where `shipping.ts` is already written.

  - Write a `tsconfig.json` that emits it with `"module": "esnext"`, `"target": "es2022"` and `"outDir": "dist"`, and build it with the native `tsc`.
  - Build it again with `tsc6` into a second folder, and confirm that the two emitted files are identical, byte for byte.

  One check runs `tsc` and prints `built` when `dist/shipping.js` exists. The other builds with `tsc6` into `dist6`, compares the two files with `diff` and must print exactly:

  ```
  identical
  ```
folder: /home/learner/lab/native/emit
setup: |
  mkdir -p /home/learner/lab/native/emit
  cat > /home/learner/lab/native/emit/shipping.ts <<'EOF'
  export function freight(weightKg: number, ratePerKg: number): number {
    return weightKg * ratePerKg
  }
  console.log(freight(12, 3.5))
  EOF
hints:
  - 'The config has the shape `{ "compilerOptions": { "module": "esnext", "target": "es2022", "outDir": "dist" }, "files": ["shipping.ts"] }`.'
  - 'Emit with the old compiler into a different folder. A `tsconfig.json` is present, so pass `--ignoreConfig` to use the options on the command line instead, as in `tsc6 --ignoreConfig --outDir dist6 --module esnext --target es2022 shipping.ts`. Without it, the compiler stops with TS5112.'
  - 'Compare with `diff dist/shipping.js dist6/shipping.js`, which prints nothing when the files are identical.'
checks:
  - name: The native build emits shipping.js
    run: cd /home/learner/lab/native/emit && tsc && test -f dist/shipping.js && echo built
    expect: built
  - name: Both compilers emit byte-identical JavaScript
    run: cd /home/learner/lab/native/emit && tsc6 --ignoreConfig --outDir dist6 --module esnext --target es2022 shipping.ts && diff dist/shipping.js dist6/shipping.js && echo identical
    expect: identical
solution: |
  cd ~/lab/native/emit
  cat > tsconfig.json <<'EOF'
  { "compilerOptions": { "module": "esnext", "target": "es2022", "outDir": "dist" }, "files": ["shipping.ts"] }
  EOF
  tsc
  tsc6 --ignoreConfig --outDir dist6 --module esnext --target es2022 shipping.ts
  diff dist/shipping.js dist6/shipping.js && echo identical
```

```task
id: native-is-version-7
title: Confirm you are running the native compiler
goal: |
  Still in `~/lab/native/emit`, write a one-line shell script, `which-tsc.sh`, that prints `native` when the `tsc` on your `PATH` reports a major version of 7, and `legacy` otherwise. The native `tsc --version` prints `Version 7.0.2`, and the old compiler prints `Version 6.0.3`.

  The check runs `sh which-tsc.sh`, which must print exactly:

  ```
  native
  ```
folder: /home/learner/lab/native/emit
setup: |
  mkdir -p /home/learner/lab/native/emit
hints:
  - '`tsc --version` prints a line such as `Version 7.0.2`.'
  - 'Match a leading `Version 7` to read the major version, instead of matching the exact patch.'
  - 'The script has the shape `tsc --version | grep -q "^Version 7" && echo native || echo legacy`.'
checks:
  - name: The script reports the native compiler
    run: cd /home/learner/lab/native/emit && sh which-tsc.sh
    expect: native
solution: |
  cd ~/lab/native/emit
  cat > which-tsc.sh <<'EOF'
  tsc --version | grep -q "^Version 7" && echo native || echo legacy
  EOF
  sh which-tsc.sh
```
