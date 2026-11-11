---
id: why-a-native-compiler
title: "Why a native compiler"
summary: "For a decade `tsc` was itself a TypeScript program, run on Node — which made it portable but slow to start and slow on large projects. TypeScript 7 is a rewrite of the same compiler in Go, compiled to a native binary, and the payoff is speed: this lesson times the native `tsc` against the last JavaScript-based `tsc` on the same 400-file project and watches the type-check drop from three-and-a-half seconds to one, then confirms the rewrite changes none of the types and none of the emitted JavaScript — same language, same output, faster."
minutes: 24
objectives:
  - "Explain that TypeScript 7 is the same compiler rewritten in Go"
  - "Describe why a native binary starts and checks faster than a Node program"
  - "Measure the native `tsc` against the JavaScript-based `tsc` on one project"
  - "Confirm the rewrite leaves the type-checking and the emitted JS unchanged"
sources:
  - title: "A 10x Faster TypeScript (TypeScript Blog)"
    url: https://devblogs.microsoft.com/typescript/typescript-native-port/
  - title: "microsoft/typescript-go — the native port"
    url: https://github.com/microsoft/typescript-go
  - title: "TypeScript Handbook: Release Notes overview"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/overview.html
resources:
  - title: "A closer look at the Go port of the TypeScript compiler"
    url: https://2ality.com/2025/03/typescript-in-go.html
    kind: article
    note: "A careful walk through why the compiler was ported to Go and what native code and shared-memory concurrency buy it. Read it after the announcement for the engineering detail behind the speed."
  - title: "TypeScript tsconfig reference"
    url: https://www.typescriptlang.org/tsconfig/
    kind: reference
    note: "Every compiler option, searchable. The native `tsc` accepts the same ones, so this stays your reference after the upgrade."
---

## The compiler used to be a TypeScript program

Every version of TypeScript up to 6 was written *in TypeScript*. The compiler you ran as `tsc` was a large JavaScript bundle that Node loaded, parsed, and executed — a program checking your programs. That design made `tsc` run anywhere Node runs, which is most places, and it kept the compiler and the language in the same codebase. The cost was speed. Before the compiler can check a single line it has to start a Node process, load megabytes of JavaScript, and let the engine warm up; and once running, it is bound by what a single-threaded garbage-collected runtime can do with a few hundred thousand nodes of syntax.

TypeScript 7 is that same compiler **rewritten in Go** and compiled to a native executable. The team ported the existing checker, not a new design — the type system, the inference, the error messages are the ones you already know — so the rewrite is about *how fast the work runs*, not *what the work decides*. Go gives it native machine code with no warm-up, a real garbage collector tuned for this shape of workload, and the ability to spread work across cores. The headline the team put on it was roughly ten times faster.

Check which compiler you are running. The native one reports version 7:

```console
$ tsc --version
Version 7.0.2
```

## Timing the two compilers on one project

Numbers beat adjectives. Generate a project with 400 small modules, each importing the one before it so the type-checker has a real graph to walk, and time a no-emit type-check with each compiler. `tsc6` here is the last JavaScript-based compiler (TypeScript 6); `tsc` is the native one (TypeScript 7).

```console
$ ls src | wc -l
     400

$ cat tsconfig.json
{ "compilerOptions": { "module": "esnext", "target": "es2022", "noEmit": true, "strict": true }, "include": ["src"] }
```

Run each three times — the first run of either primes the filesystem cache, and you want to compare steady state, not a cold disk:

```console
$ for r in 1 2 3; do /usr/bin/time -p tsc6 -p tsconfig.json; done 2>&1 | grep real
real 3.47
real 3.27
real 3.47

$ for r in 1 2 3; do /usr/bin/time -p tsc -p tsconfig.json; done 2>&1 | grep real
real 1.11
real 0.82
real 1.50
```

The JavaScript compiler settles around three and a half seconds; the native one around one. On a 400-file project that is roughly three times faster, and the gap widens with size — most of the JavaScript compiler's three seconds is fixed overhead (process start, bundle load, warm-up) that the native binary simply does not pay, plus per-file work that native code does faster. On the million-line codebases the team measured, the same change takes a type-check from over a minute to under ten seconds. The exact multiple depends on the project; the direction never does.

A smaller thing you can feel: the native compiler signals failure with exit code 1, where the old one used 2. Any script that only checks "did `tsc` succeed" (`tsc && ...`) behaves the same, but a script that matched the specific number 2 needs a second look.

## The rewrite changes speed, not meaning

A faster compiler would be worthless if it decided types differently. It does not. Compile one ordinary file with each compiler and compare the emitted JavaScript byte for byte:

```console
$ cat app.ts
export function area(w: number, h: number): number {
  return w * h
}
console.log(area(3, 4))

$ tsc -p tsconfig.emit.json

$ tsc6 -p tsconfig.emit6.json

$ diff out6/app.js out7/app.js && echo IDENTICAL
IDENTICAL
```

Same output. The type-checking matches too — a program the native compiler rejects, the JavaScript compiler rejected, with the same error code and the same message, because it is the same checker underneath. This is what makes the upgrade a *performance* upgrade and not a rewrite of your code's meaning: you are swapping the engine, not the rules. The rules do move between major versions — 7 removes some long-deprecated options, which the rest of this module is about — but those are deliberate language decisions, not accidents of the port.

```quiz
id: native-what-changed
question: "TypeScript 7 rewrites the compiler in Go. What does that rewrite change about how your code is checked and emitted?"
options:
  - text: "Nothing about the result — it is the same checker and the same emit, running faster; what changes is speed"
    correct: true
  - "The type system is simpler, so some programs that failed before now pass"
  - "The emitted JavaScript is now Go, not JavaScript"
  - "Types are checked more strictly, so every project needs changes to compile"
explain: "The Go port reimplements the existing compiler. The types it infers and the JavaScript it emits are unchanged; the point of the rewrite is that the same work runs natively, without Node's start-up and warm-up, so it finishes far sooner. Separate language changes in 7 (removed options) are deliberate, not side effects of the port."
```

```quiz
id: native-why-faster
question: "Why does the native `tsc` start and run so much faster than the JavaScript-based one on a large project?"
options:
  - text: "It is native machine code with no Node start-up or bundle load and no engine warm-up, and it can use multiple cores"
    correct: true
  - "It skips type-checking and only emits JavaScript"
  - "It caches results to disk, so the second run is free"
  - "It is written in a faster version of JavaScript"
explain: "A Node-based `tsc` must spin up a process, load a large JavaScript bundle, and let the JIT warm up before it checks anything, then runs single-threaded. A native binary pays none of that fixed cost and can parallelise, which is why the gap grows with project size."
```

```mistakes
- **Thinking a faster compiler means looser checking.** It is the same checker. If 7 reports a new error, it is because 7 removed a deprecated option or changed a documented default — not because the port checks differently. Read the error; it names the option.
- **Measuring one cold run.** The first run of either compiler pays for a cold filesystem cache. Time each compiler a few times and compare the steady state, the way this lesson did, or you are mostly measuring your disk.
- **Expecting the full 10x on a tiny project.** Most of the old compiler's time on a small project is fixed start-up. The native binary's advantage shows most where there is real work — hundreds or thousands of files — because that is where the old overhead was proportionally largest... and where you were actually waiting.
- **Matching `tsc`'s exact exit code.** The native compiler exits 1 on error, not 2. Scripts that test success with `tsc && next` are fine; scripts that hard-coded `== 2` are not.
```

## Practice

```task
id: native-emit-identical
title: Prove the two compilers emit the same JavaScript
goal: |
  Work in `~/lab/native/emit`. A `shipping.ts` is already there. Write a
  `tsconfig.json` that type-checks and emits it with `"module": "esnext"`,
  `"target": "es2022"`, and `"outDir": "dist"`, then build it twice — once with
  the native `tsc` (version 7) and once with `tsc6` (version 6) into a second
  directory — and confirm the two emitted files are byte-for-byte identical.

  A check that compiles with each compiler and diffs the output should print:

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
  - 'Shape: `{ "compilerOptions": { "module": "esnext", "target": "es2022", "outDir": "dist" }, "files": ["shipping.ts"] }`.'
  - 'Emit with the old compiler into a different folder. Because a `tsconfig.json` is present, pass `--ignoreConfig` so the command-line options are used: `tsc6 --ignoreConfig --outDir dist6 --module esnext --target es2022 shipping.ts`.'
  - 'Compare with `diff dist/shipping.js dist6/shipping.js` — no output means identical.'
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
  Still in `~/lab/native/emit`, write a one-line shell script `which-tsc.sh` that
  prints `native` when the default `tsc` on your PATH reports a major version of
  7, and `legacy` otherwise. The native compiler's `tsc --version` prints
  `Version 7.0.2`; the old one prints `Version 6.x`.

  Running `sh which-tsc.sh` should print:

  ```
  native
  ```
folder: /home/learner/lab/native/emit
setup: |
  mkdir -p /home/learner/lab/native/emit
hints:
  - '`tsc --version` prints a line like `Version 7.0.2`.'
  - 'Grep for a leading `Version 7` to read the major version robustly, rather than matching the exact patch.'
  - 'Shape: `tsc --version | grep -q "^Version 7" && echo native || echo legacy`.'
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
