---
id: running-without-a-build
title: Running without a build
summary: "You do not have to compile to a .js file before running. Modern Node strips the types out of a .ts file and runs it directly, and tsx does the same with a transform that handles more. Both are fast because they skip type-checking entirely — which is the catch, and the reason tsc still has a job. You will also meet the line between syntax that can simply be erased and syntax that cannot."
minutes: 25
objectives:
  - Run a .ts file directly with node, with no separate compile step
  - Explain that node and tsx erase types without checking them
  - Run a file with tsx and say how it differs from node's type stripping
  - Tell erasable syntax from syntax that node's strip-only mode rejects
  - Choose between running directly and compiling, by what you need
sources:
  - title: "Node.js: Running TypeScript natively"
    url: https://nodejs.org/api/typescript.html
  - title: "tsx: the TypeScript Execute runtime"
    url: https://tsx.is/
  - title: "TypeScript: erasableSyntaxOnly"
    url: https://www.typescriptlang.org/tsconfig/#erasableSyntaxOnly
resources:
  - title: "Type stripping in Node.js"
    url: https://nodejs.org/api/typescript.html#type-stripping
    kind: docs
    note: "Exactly what Node does and does not support when it runs a .ts file, including why enums are refused. The authority for this lesson's strip-only rule."
  - title: "tsx on GitHub"
    url: https://github.com/privatenumber/tsx
    kind: docs
    note: "The runner used for the test and tooling lessons later. Read what it adds over node and what it still does not do — type-checking."
---

## Running the source directly

Compiling to a `.js` file and running that is one way, but during development it is a chore: edit, compile, run, repeat. Modern Node skips the middle step. Hand `node` a `.ts` file and it strips the types out in memory and runs what is left:

```console runnable
$ mkdir -p ~/lab/running-typescript/no-build

$ cd ~/lab/running-typescript/no-build

$ cat > run.ts <<'EOF'
let count: number = 3
count = count + 4
console.log(`count is ${count}`)
EOF

$ node run.ts
count is 7
```

No `tsc`, no `.js` file, no build. Node saw the `.ts` extension, removed the `: number` annotation — the only non-JavaScript part — and ran the rest. This is called **type stripping**, and it has been built into Node since version 22.18; on an older Node you would add the `--experimental-strip-types` flag to switch it on. The sandbox's Node has it on by default, which is why the bare `node run.ts` worked.

Here is the crucial thing about it. Node strips the types; it does **not check them**. Watch what happens with a file that has a real type error:

```console runnable
$ cat > bad.ts <<'EOF'
const x: number = "not a number"
console.log(x)
EOF

$ node bad.ts
not a number
```

Node printed `not a number` and did not complain. It erased the `: number`, which left `const x = "not a number"` — perfectly good JavaScript — and ran it. The type error was never seen, because **nothing type-checked the file**. The checker is `tsc`, and it is still there to catch exactly this:

```console runnable
$ tsc --noEmit bad.ts
bad.ts(1,7): error TS2322: Type 'string' is not assignable to type 'number'.
```

So the full picture during development is two tools doing two jobs: `node` (or your editor's background process) runs the code fast by erasing types, and `tsc --noEmit` checks the types. Neither replaces the other. Trusting `node file.ts` alone means running code no one type-checked, which throws away the whole reason for the `.ts`.

```quiz
id: nobuild-node-no-check
question: You run `node app.ts` and it prints output with no error, but `app.ts` has an obvious type mistake. How?
options:
  - Node fixed the mistake automatically
  - text: Node strips the types and runs the code without type-checking it; only tsc checks
    correct: true
  - The mistake is in a part of the file that did not run
  - Node silently compiled it with tsc first
explain: "Node's type stripping removes annotations and runs the remaining JavaScript. It never type-checks, so a type error produces no complaint at runtime. `tsc --noEmit` is what catches the mistake. Running directly is for speed; checking is a separate step you still need."
```

## tsx: a runner that transforms more

`tsx` is a separate runner, installed in this sandbox, that also executes `.ts` files directly — and runs the same whether your Node is new or old, because it does the transforming itself with a fast bundler (esbuild) rather than relying on Node's built-in stripping:

```console runnable
$ tsx run.ts
count is 7

$ tsx bad.ts
not a number
```

Same results, and — note — `tsx bad.ts` also printed `not a number` without objecting. **tsx does not type-check either.** Like Node, it erases the types and runs; it is a runner, not a checker. The difference between tsx and Node's stripping is not checking — neither checks — but *how much syntax they handle*, which the next section shows.

## Erasable syntax, and syntax that is not

Type stripping works by deleting the type parts and leaving the rest. That only works when the type parts can be *cleanly deleted* with nothing left to compute at runtime. A `: number` annotation, an `interface`, a `type` alias — all pure types, all erasable. But a few TypeScript constructs are not just types: they generate real JavaScript. An `enum` is the classic one — it builds an object at runtime — and Node's strip-only mode refuses it rather than guess:

```console runnable
$ cat > colors.ts <<'EOF'
enum Direction { North, East, South, West }
const d: Direction = Direction.East
console.log(d, Direction[d])
EOF

$ node colors.ts
enum Direction { North, East, South, West }
^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

SyntaxError [ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX]: TypeScript enum is not supported in strip-only mode
```

Node points at the `enum`, names the error `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`, and stops. An enum is not erasable: `Direction.East` and `Direction[d]` need an object to exist at runtime, and stripping cannot invent one. `tsx`, which does a full transform rather than a strip, handles it:

```console runnable
$ tsx colors.ts
1 East
```

`tsx` built the enum object, so `Direction.East` is `1` and `Direction[1]` is `"East"`, giving `1 East`. This is the one real difference between the two runners: Node strips (fast, erasable syntax only), tsx transforms (handles enums, decorators, and the rest). There is also a compiler option, `erasableSyntaxOnly`, that makes `tsc` itself reject non-erasable syntax like enums, so a whole codebase stays runnable by plain Node; [[tsconfig-in-depth]] and [[enums-and-const]] both come back to this. For now, the rule of thumb: prefer erasable constructs, and when you need an enum, know that `node file.ts` will not run it but `tsx` and a real compile will.

```quiz
id: nobuild-enum-strip
question: "`node colors.ts` fails with `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` on an `enum`, but `tsx colors.ts` runs it. Why?"
options:
  - tsx is a newer version of node
  - text: An enum generates a runtime object, which cannot be produced by stripping types; tsx does a full transform, node's strip-only mode does not
    correct: true
  - The enum had a syntax error that tsx tolerates
  - node cannot run any TypeScript, only tsx can
explain: "Type stripping only deletes; it cannot create the object an `enum` needs at runtime, so Node's strip-only mode refuses it. tsx transforms the code rather than stripping it, so it emits the enum object and runs. Pure-type constructs erase cleanly; enums, and a few others, do not."
```

```quiz
id: nobuild-which-tool
question: During development you want fast feedback AND confidence the types are right. What runs both?
options:
  - "`node app.ts` alone, since it checks and runs"
  - "`tsx app.ts` alone, since tsx type-checks"
  - text: "A runner (node or tsx) for the running, plus `tsc --noEmit` for the checking"
    correct: true
  - "`tsc app.ts`, since compiling also runs the program"
explain: "Runners execute by erasing types and never check them; `tsc --noEmit` checks and never runs. You need both: the runner for output, the checker for safety. `tsc app.ts` only emits JavaScript — it does not run anything."
```

```mistakes
- **Trusting `node file.ts` to catch type errors.** It never type-checks. A clean run proves the code executed, not that the types are sound. Keep `tsc --noEmit` in the loop.
- **Thinking tsx type-checks because it understands more syntax.** tsx transforms more than Node's stripper, but it still does not check types. More syntax handled is not more safety.
- **Being surprised that an enum will not run under node.** Enums are not erasable. Use tsx, compile with tsc, or avoid enums in code meant to run under plain Node.
- **Shipping the output of a runner.** tsx and node run the source; they are development tools. Production builds still go through a compiler or bundler, covered in [[building-and-bundling]].
```

## Practice

```task
id: nobuild-run-direct
title: Run a program three ways
goal: |
  Work in `~/lab/running-typescript/no-build`.

  Write `sum.ts` that declares an array of numbers, reduces it to a total, and prints `total: <n>`. The program must type-check cleanly.

  Then confirm it runs three ways: with `node sum.ts`, with `tsx sum.ts`, and — after compiling with `tsc sum.ts` — with `node sum.js`. All three must print the same total line.
setup: |
  mkdir -p /home/learner/lab/running-typescript/no-build
hints:
  - '`const nums = [2, 4, 6]` then `nums.reduce((a, b) => a + b, 0)` gives the total.'
  - 'Run the source directly with `node sum.ts` and `tsx sum.ts`; compile with `tsc sum.ts` to get `sum.js`.'
  - 'Print with a template literal so the shape is exactly `total: 12`.'
checks:
  - name: node runs the source and prints a total line
    run: cd /home/learner/lab/running-typescript/no-build && node sum.ts
    match: '^total: [0-9]+$'
  - name: tsx runs the source and prints the same thing
    run: cd /home/learner/lab/running-typescript/no-build && tsx sum.ts
    match: '^total: [0-9]+$'
  - name: Compiling then running the output agrees with running the source
    run: cd /home/learner/lab/running-typescript/no-build && tsc sum.ts && test "$(node sum.js)" = "$(node sum.ts)" && echo same
    expect: same
solution: |
  cd ~/lab/running-typescript/no-build
  cat > sum.ts <<'EOF'
  const nums: number[] = [2, 4, 6]
  const total = nums.reduce((a, b) => a + b, 0)
  console.log(`total: ${total}`)
  EOF
  node sum.ts
  tsx sum.ts
  tsc sum.ts && node sum.js
```

```task
id: nobuild-erasable
title: Find the line node will not run
goal: |
  Still in `~/lab/running-typescript/no-build`, write `shape.ts` that uses an `enum` (any enum, used at least once). Confirm two facts and record them:

  - Running it with `node shape.ts` fails. Capture node's error into `node-error.txt`.
  - Running it with `tsx shape.ts` succeeds. Capture its output into `tsx-output.txt`.
setup: |
  mkdir -p /home/learner/lab/running-typescript/no-build
hints:
  - 'A small enum and one use is enough: `enum Size { S, M, L }` then `console.log(Size.M)`.'
  - 'node writes the error to standard error: `node shape.ts 2> node-error.txt`.'
  - 'tsx writes output to standard out: `tsx shape.ts > tsx-output.txt`.'
checks:
  - name: shape.ts contains an enum
    run: cd /home/learner/lab/running-typescript/no-build && grep -Eq '^[[:space:]]*enum[[:space:]]' shape.ts && echo ok
    expect: ok
  - name: node's refusal was captured, naming the unsupported-syntax error
    run: cd /home/learner/lab/running-typescript/no-build && grep -q 'ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX' node-error.txt && echo ok
    expect: ok
  - name: tsx ran it and produced output
    run: cd /home/learner/lab/running-typescript/no-build && test -s tsx-output.txt && test "$(tsx shape.ts)" = "$(cat tsx-output.txt)" && echo ok
    expect: ok
solution: |
  cd ~/lab/running-typescript/no-build
  cat > shape.ts <<'EOF'
  enum Size { S, M, L }
  const chosen: Size = Size.M
  console.log(`size ${chosen} is M`)
  EOF
  node shape.ts 2> node-error.txt || true
  cat node-error.txt
  tsx shape.ts > tsx-output.txt
  cat tsx-output.txt
```
