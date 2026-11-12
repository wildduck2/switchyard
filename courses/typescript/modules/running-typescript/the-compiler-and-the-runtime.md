---
id: the-compiler-and-the-runtime
title: The compiler and the runtime
summary: "tsc does two jobs that happen to live in one command: it checks types, and it emits JavaScript. Separating them is the key idea. You will see how to check without emitting, how to emit without a type being safe, and how one compiler option — the target — changes the JavaScript that comes out, turning a modern operator into the older code an older engine understands."
minutes: 25
objectives:
  - "Separate tsc's two jobs: type-checking and emitting JavaScript"
  - Check a file without writing output using --noEmit
  - Read how the target option changes the emitted JavaScript
  - See a modern operator down-levelled into older JavaScript, and left alone at a high enough target
  - Know that TypeScript 7 removed the ES5 target and outFile
sources:
  - title: "TypeScript Handbook: The Basics — Emitting with Errors"
    url: https://www.typescriptlang.org/docs/handbook/2/basic-types.html
  - title: "tsconfig reference: target"
    url: https://www.typescriptlang.org/tsconfig/#target
  - title: "tsconfig reference: noEmit"
    url: https://www.typescriptlang.org/tsconfig/#noEmit
resources:
  - title: "TypeScript 7 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/overview.html
    kind: docs
    note: "The native compiler and the options it dropped, including the ES5 target and outFile. The source for the removals this lesson names."
  - title: "tsconfig reference (all options)"
    url: https://www.typescriptlang.org/tsconfig/
    kind: reference
    note: "The full compiler-option list. Find target in it to see every value and the JavaScript version it means, so the names ES2019, ES2020 and ESNext stop being arbitrary."
---

## Two jobs, one command

`tsc` does two separable things. It **type-checks**: it reads your annotations and the structure of your code and reports anything inconsistent. And it **emits**: it writes out JavaScript with the types stripped. The last lesson showed both happening at once, and showed that they are not actually tied together — a type error did not stop the emit. This lesson pulls them fully apart, because almost everything you will do with TypeScript is one job or the other, rarely both.

Start with a small, correct file:

```console runnable
$ mkdir -p ~/lab/running-typescript/compiler-and-runtime

$ cd ~/lab/running-typescript/compiler-and-runtime

$ cat > demo.ts <<'EOF'
const nums = [1, 2, 3]
const doubled = nums.map((n) => n * 2)
console.log(doubled.join(", "))
EOF
```

## Checking without emitting

Most of the time you run `tsc` not to produce JavaScript but to ask *is this code sound?* — in an editor, in a pre-commit hook, in CI. The `--noEmit` flag does exactly that: check everything, write nothing.

```console runnable
$ tsc --noEmit demo.ts

$ echo "exit status $?"
exit status 0

$ ls
demo.ts
```

No output and exit status 0 mean the file type-checks. And `ls` shows only `demo.ts`: **no `demo.js` was written.** `--noEmit` is the type-checker with the emit turned off. This is how a project with hundreds of files answers "does it all still type-check?" in one command, while a separate tool — a bundler, or `node` itself — handles turning the code into something that runs. You will meet that split properly in [[building-and-bundling]]; for now, hold onto the idea that *checking* and *building* can be two different commands run by two different tools.

Now emit for real, to have the output to look at:

```console runnable
$ tsc demo.ts

$ cat demo.js
"use strict";
const nums = [1, 2, 3];
const doubled = nums.map((n) => n * 2);
console.log(doubled.join(", "));
```

The `const`, the arrow function `(n) => n * 2`, the `.map` and `.join` all survived untouched, because the JavaScript runtime already understands every one of them. The compiler only had to drop the (absent here) types and add `"use strict";` and semicolons. When the source uses only features the target runtime supports, emitting is almost a copy.

```quiz
id: compiler-noemit
question: You run `tsc --noEmit app.ts` and it prints nothing, exiting 0. What do you know?
options:
  - The file was compiled to app.js successfully
  - text: The file type-checks, and no JavaScript was written
    correct: true
  - The file is empty
  - tsc could not find the file
explain: "`--noEmit` runs the type-checker and suppresses output. Silence and a zero exit mean the types are sound; the lack of an `app.js` is the point of the flag. This is the mode editors and CI use — they want the verdict, not the build."
```

```quiz
id: compiler-two-jobs
question: Which statement best describes tsc?
options:
  - It runs TypeScript directly, like an interpreter
  - text: It type-checks the code and emits JavaScript, two jobs you can run separately
    correct: true
  - It bundles the code into a single file for the browser
  - It converts JavaScript into TypeScript
explain: "tsc never runs your program — a runtime does that. Its two jobs are checking types and emitting JavaScript, and they are separable: `--noEmit` checks without emitting, and a bundler can emit without tsc's checker. Bundling many files into one is a bundler's job, not tsc's."
```

## The target changes the output

The second job — emit — is not fixed. The `target` option says which version of JavaScript to emit, and the compiler rewrites anything newer than that into code the target understands. This matters when your code must run on an older engine that has not caught up to the newest syntax.

Here is a file using the nullish-coalescing operator `??`, which returns its right side only when the left is `null` or `undefined`. That operator was added to JavaScript in the ES2020 edition:

```console runnable
$ cat > nc.ts <<'EOF'
const label = (s: string | null) => s ?? "none"
console.log(label(null))
EOF
```

Emit it for an older target, ES2019, which predates `??`:

```console runnable
$ tsc --target es2019 --outDir out-es2019 nc.ts

$ cat out-es2019/nc.js
"use strict";
const label = (s) => s !== null && s !== void 0 ? s : "none";
console.log(label(null));
```

The `??` is gone. The compiler **down-levelled** it: `s ?? "none"` became `s !== null && s !== void 0 ? s : "none"`, the same behaviour written in operators ES2019 already had. (`void 0` is a reliably-`undefined` value; the compiler uses it rather than the name `undefined`, which in old JavaScript could be shadowed.) Now emit the same file for ES2020, where `??` exists:

```console runnable
$ tsc --target es2020 --outDir out-es2020 nc.ts

$ cat out-es2020/nc.js
"use strict";
const label = (s) => s ?? "none";
console.log(label(null));
```

The `??` stayed, because ES2020 engines understand it and there is nothing to rewrite. Same source, two outputs, chosen by one option. The higher the target, the less the compiler rewrites and the closer the output is to your source; the lower the target, the more it transforms, to reach engines that are further behind. The `--outDir` flag just kept the two outputs in separate folders so neither overwrote the other.

## A removal TypeScript 7 made

For many years the lowest target was `es5`, which could emit code old enough for Internet Explorer. TypeScript 7 removed it, along with the old `outFile` option that concatenated everything into one script. Ask for them and the compiler refuses:

```console runnable
$ tsc --target es5 nc.ts
error TS5108: Option 'target=ES5' has been removed. Please remove it from your configuration.

$ tsc --outFile bundle.js nc.ts
error TS5102: Option 'outFile' has been removed. Please remove it from your configuration.
```

`TS5108` and `TS5102` are the codes for *this option is gone*. The reasoning is that the engines that needed ES5 output are no longer worth supporting, and bundling is a bundler's job. The lowest target now is `es2015` (also spelled `es6`), and when you have no old engines to reach — a server you control, a modern browser — the right answer is a high target, or `esnext`, which means *the newest the compiler knows*. [[tsconfig-in-depth]] goes through the whole list and what each one turns on.

```quiz
id: compiler-target-down-level
question: A file uses `??`. You compile it with `--target es2019` and the output has no `??` in it. Why?
options:
  - tsc deleted the operator because es2019 forbids it
  - text: "`??` was added in ES2020, so for an ES2019 target tsc rewrote it into older operators with the same behaviour"
    correct: true
  - The operator was a type, so it was erased
  - es2019 is not a valid target
explain: "Down-levelling rewrites newer syntax into equivalent older code the target understands. `??` arrived in ES2020, so an ES2019 target gets `x !== null && x !== void 0 ? x : y` instead. Target it at ES2020 or higher and the `??` is left in place."
```

```mistakes
- **Thinking `--noEmit` is a lesser compile.** It is a full type-check; it just suppresses the output. Editors and CI run exactly this. The emit is the optional half.
- **Assuming the output looks like the source.** At a low target the compiler rewrites modern syntax heavily. If the emitted JavaScript surprises you, check the target.
- **Reaching for `--target es5`.** It is gone in TypeScript 7. The floor is `es2015`. If a tutorial tells you to use es5, it predates the native compiler.
- **Using `outFile` to make one bundle.** Also gone. Bundling is a bundler's job — esbuild, Rollup, tsup — covered in [[building-and-bundling]].
```

## Practice

```task
id: compiler-check-only
title: Check a whole directory without building
goal: |
  Work in `~/lab/running-typescript/compiler-and-runtime`.

  Write two files. `ok.ts` should type-check cleanly — any small correct program. `broken.ts` should contain a type error (for example, a `number`-typed variable assigned a string).

  Then run a single `tsc --noEmit` over both files at once so the compiler reports the error in `broken.ts`, and confirm no `.js` files were written for either.
setup: |
  mkdir -p /home/learner/lab/running-typescript/compiler-and-runtime
hints:
  - 'You can pass several files to tsc at once: `tsc --noEmit ok.ts broken.ts`.'
  - 'A clean file can be as small as `export const n: number = 1` — the `export` keeps it from clashing with other files''s names.'
  - 'After running, `ls *.js` should find nothing; `--noEmit` writes no output.'
checks:
  - name: Both source files exist
    run: cd /home/learner/lab/running-typescript/compiler-and-runtime && test -f ok.ts && test -f broken.ts && echo ok
    expect: ok
  - name: A --noEmit check reports exactly one errored file, broken.ts, and writes no JavaScript
    run: cd /home/learner/lab/running-typescript/compiler-and-runtime && rm -f ok.js broken.js; tsc --noEmit ok.ts broken.ts 2>&1 | grep -c '^broken.ts'; ls ok.js broken.js 2>/dev/null | wc -l | tr -d ' '
    match: '1\n0'
solution: |
  cd ~/lab/running-typescript/compiler-and-runtime
  echo 'export const n: number = 1' > ok.ts
  printf 'export const bad: number = "oops"\n' > broken.ts
  tsc --noEmit ok.ts broken.ts
  ls *.js 2>/dev/null || echo "no js written"
```

```task
id: compiler-target-diff
title: Make the target show in the output
goal: |
  Still in `~/lab/running-typescript/compiler-and-runtime`, write `optional.ts` that uses optional chaining `?.` — for example reading a property off a value that might be `null`. Optional chaining, like `??`, was added in ES2020.

  Compile it twice: once with `--target es2019 --outDir low` and once with `--target es2020 --outDir high`. The low output must have rewritten the `?.` away; the high output must still contain `?.`.
setup: |
  mkdir -p /home/learner/lab/running-typescript/compiler-and-runtime
hints:
  - 'Put the chain in a function whose parameter is `User | null`, so the optional access is meaningful: `return user?.address?.city`. A `const` that is literally `null` narrows to nothing and will not type-check.'
  - 'Two separate compiles with different `--outDir` keep the outputs apart.'
  - 'Check the outputs with `grep` for the `?.` characters.'
checks:
  - name: The ES2020 output keeps optional chaining and the ES2019 output does not
    run: cd /home/learner/lab/running-typescript/compiler-and-runtime && tsc --target es2019 --outDir low optional.ts && tsc --target es2020 --outDir high optional.ts && grep -q '?\.' high/optional.js && ! grep -q '?\.' low/optional.js && echo differ
    expect: differ
solution: |
  cd ~/lab/running-typescript/compiler-and-runtime
  cat > optional.ts <<'EOF'
  type User = { address?: { city?: string } }
  function cityOf(user: User | null): string {
    return user?.address?.city ?? "unknown"
  }
  console.log(cityOf(null))
  EOF
  tsc --target es2019 --outDir low optional.ts
  tsc --target es2020 --outDir high optional.ts
  echo "--- low ---"; cat low/optional.js
  echo "--- high ---"; cat high/optional.js
```
