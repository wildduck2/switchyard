---
id: building-a-typed-pipe
title: "Building a typed pipe"
summary: "A `pipe` threads a value through a chain of functions, each one's output feeding the next; typing it well means the compiler works out the final result type on its own, by walking the tuple of functions with a recursive conditional type that uses `infer` to pull each stage's output and feed it in as the next stage's input. This capstone lesson assembles everything in the module — variadic tuples, a recursive conditional type, and `infer` — into a working `pipe`, confirms the computed output type with the error probe, and is honest about what this simple version does and does not check."
minutes: 28
objectives:
  - "Write a `pipe(input, ...fns)` that threads a value through a chain of functions"
  - "Type the functions as a variadic tuple `Fns extends readonly Fn[]`"
  - "Compute the result type with a recursive conditional type that `infer`s each stage"
  - "Confirm the computed output type with the assignability probe"
  - "Know the limit: this simple pipe infers the result but does not enforce stage-to-stage types"
sources:
  - title: "TypeScript 4.0 release notes: Variadic Tuple Types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-0.html#variadic-tuple-types
  - title: "TypeScript Handbook: Conditional Types - Inferring Within Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html#inferring-within-conditional-types
resources:
  - title: "TypeScript 4.1 release notes: Recursive conditional types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-1.html#recursive-conditional-types
    kind: reference
    note: "The result type recurses over the function tuple one stage at a time. This is the feature that makes a conditional type allowed to call itself in a branch."
  - title: "MDN: Array.prototype.reduce()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/reduce
    kind: docs
    note: "At runtime the pipe is a single `reduce` that calls each function on the accumulated value. This is the reference for that reduction."
---

## Threading a value through a chain

A `pipe` takes a starting value and a list of functions, and runs the value through each function in turn: the first function's output is the second's input, and so on. At runtime that is a one-line `reduce`. The interesting part is the type: we want the compiler to figure out, on its own, what type comes out the far end.

Here is the whole thing. Read the runtime first — `fns.reduce((acc, fn) => fn(acc), input)` — then the type machinery above it:

```console runnable
$ mkdir -p ~/lab/recursive-and-variadic-types

$ cd ~/lab/recursive-and-variadic-types

$ cat > pipe.ts <<'EOF'
type Fn = (arg: any) => any

type PipeResult<In, Fns extends readonly Fn[]> =
  Fns extends readonly [(arg: In) => infer Out, ...infer Rest extends readonly Fn[]]
    ? PipeResult<Out, Rest>
    : In

function pipe<In, Fns extends readonly Fn[]>(
  input: In,
  ...fns: Fns
): PipeResult<In, Fns> {
  return fns.reduce((acc, fn) => fn(acc), input) as PipeResult<In, Fns>
}

const out = pipe(
  5,
  (n: number) => n + 1,
  (n: number) => `#${n}`,
  (s: string) => s.length,
)
console.log(out)
EOF

$ tsc --noEmit pipe.ts

$ node pipe.ts
2
```

The value `5` goes in. `n + 1` makes `6`, `` `#${n}` `` makes the string `"#6"`, and `s.length` makes `2` — so the program prints `2`. The runtime is a plain reduction; everything else is the compiler computing the output type.

## How the result type is computed

`PipeResult<In, Fns>` is a recursive conditional type that walks the function tuple one stage at a time:

```text
type PipeResult<In, Fns extends readonly Fn[]> =
  Fns extends readonly [(arg: In) => infer Out, ...infer Rest extends readonly Fn[]]
    ? PipeResult<Out, Rest>
    : In
```

Read the pattern on the second line. It asks: is `Fns` a tuple whose **first** element is a function taking the current input `In` and returning some `infer Out`, followed by a **rest** `infer Rest` of the remaining functions? If yes, recurse with `Out` as the new input and `Rest` as the remaining functions — the output of this stage becomes the input of the next. If no (the tuple is empty), stop and return `In`, which by then is the type after the last function ran.

Trace the example: start with `In = number`. First function returns `number`, recurse with `number`. Second returns `string`, recurse with `string`. Third returns `number` (`s.length`), recurse with `number`. No functions left, return `number`. That is the computed output type — and you can read it straight off the compiler with the assignability probe. Copy `pipe.ts`, append a line that assigns `out` to a `string`, and let the error name the real type:

```console runnable
$ cp pipe.ts reveal.ts

$ printf '\nconst check: string = out\n' >> reveal.ts

$ tsc --noEmit reveal.ts
reveal.ts(23,7): error TS2322: Type 'number' is not assignable to type 'string'.
```

`out` is `number` — exactly what the walk computed. The pipe's final type was never written down by hand; the recursive conditional type derived it from the chain of functions.

```quiz
id: tp-infer-role
question: "In `Fns extends readonly [(arg: In) => infer Out, ...infer Rest] ? PipeResult<Out, Rest> : In`, what does `infer Out` capture?"
options:
  - text: "The return type of the first function in the remaining tuple, which becomes the next stage's input"
    correct: true
  - "The argument type of the first function"
  - "The entire function tuple"
  - "The number of functions left"
explain: "`infer Out` binds the return type of the current first function. The recursion then feeds that `Out` in as the new `In`, so each stage's output becomes the next stage's input — exactly how the value flows at runtime."
```

```quiz
id: tp-base-case
question: "What is the base case of `PipeResult` — the `: In` branch?"
options:
  - text: "When no functions remain, the result is the current `In`, which is the type after the last function ran"
    correct: true
  - "When the first function returns `never`"
  - "When `In` is `any`"
  - "There is no base case; it recurses forever"
explain: "When `Fns` no longer matches `[firstFn, ...rest]` — i.e. the tuple is empty — the conditional takes the `: In` branch and returns the accumulated input type. That `In` has been updated at every step, so it is the final output type."
```

```mistakes
- **Expecting this pipe to catch a type mismatch between stages.** It does not. If stage 2 expects a `string` but stage 1 returns a `number`, the pattern `(arg: In) => infer Out` simply stops matching, the recursion ends early, and you get a possibly-wrong result type with no error. Enforcing stage compatibility needs a more elaborate type that checks each adjacent pair; this version computes the output of a well-formed chain.
- **Using `Fn = (arg: unknown) => unknown` as the constraint.** `unknown` as the parameter type makes the stage functions reject ordinary inputs, because a caller's `(n: number) => ...` is not assignable to `(arg: unknown) => ...`. The `any` parameter in `Fn` is the pragmatic choice that lets each stage declare its own input type.
- **Forgetting the `extends readonly Fn[]` on the `infer Rest`.** Writing `...infer Rest` without the constraint leaves `Rest` as `unknown[]`, and the recursive call `PipeResult<Out, Rest>` then fails its own constraint. Constrain the inferred rest to the tuple type the recursion expects.
- **Casting the `reduce` result away and assuming it is sound.** The `as PipeResult<In, Fns>` is an assertion the runtime cannot verify; it is correct only because the reduction really does apply each function in order. Keep the runtime faithful to the type, since the compiler trusts the cast.
```

## Practice

```task
id: tp-numeric-pipe
title: Build the pipe and run a numeric chain
goal: |
  Work in `~/lab/recursive-and-variadic-types`. Write `numpipe.ts` containing the full `Fn`, `PipeResult` and `pipe` definitions from the lesson. Then thread `3` through two functions — double it, then add one — and print the result:

  ```
  7
  ```

  (`3 * 2` is `6`, then `6 + 1` is `7`.) The pipe computes the output type as `number` and the program prints the value.
setup: |
  mkdir -p /home/learner/lab/recursive-and-variadic-types
hints:
  - 'Copy the `type Fn`, `type PipeResult` and `function pipe` definitions exactly from the lesson.'
  - 'Call `pipe(3, (n: number) => n * 2, (n: number) => n + 1)`.'
  - 'Each stage function annotates its own parameter type, e.g. `(n: number)`.'
checks:
  - name: The file type-checks cleanly
    run: cd /home/learner/lab/recursive-and-variadic-types && tsc --noEmit numpipe.ts && echo clean
    expect: clean
  - name: It defines the recursive result type
    run: cd /home/learner/lab/recursive-and-variadic-types && grep -q 'PipeResult<Out, Rest>' numpipe.ts && echo ok
    expect: ok
  - name: It prints the final value
    run: cd /home/learner/lab/recursive-and-variadic-types && node numpipe.ts
    expect: '7'
solution: |
  cd ~/lab/recursive-and-variadic-types
  cat > numpipe.ts <<'EOF'
  type Fn = (arg: any) => any

  type PipeResult<In, Fns extends readonly Fn[]> =
    Fns extends readonly [(arg: In) => infer Out, ...infer Rest extends readonly Fn[]]
      ? PipeResult<Out, Rest>
      : In

  function pipe<In, Fns extends readonly Fn[]>(
    input: In,
    ...fns: Fns
  ): PipeResult<In, Fns> {
    return fns.reduce((acc, fn) => fn(acc), input) as PipeResult<In, Fns>
  }

  const out = pipe(
    3,
    (n: number) => n * 2,
    (n: number) => n + 1,
  )
  console.log(out)
  EOF
  tsc --noEmit numpipe.ts
  node numpipe.ts
```

```task
id: tp-string-pipe
title: Thread a string through a chain that changes type
goal: |
  Still in `~/lab/recursive-and-variadic-types`, write `strpipe.ts` with the same `Fn`, `PipeResult` and `pipe`. Thread the string `"hello"` through two stages: uppercase it, then take its length. Print:

  ```
  5
  ```

  The chain starts as `string` and ends as `number` — the pipe follows the type through the change of stage, just as the value changes at runtime.
setup: |
  mkdir -p /home/learner/lab/recursive-and-variadic-types
hints:
  - 'Reuse the full pipe definitions; only the chain changes.'
  - 'Call `pipe("hello", (s: string) => s.toUpperCase(), (s: string) => s.length)`.'
  - 'The first stage returns a `string`, the second returns a `number`.'
checks:
  - name: The file type-checks cleanly
    run: cd /home/learner/lab/recursive-and-variadic-types && tsc --noEmit strpipe.ts && echo clean
    expect: clean
  - name: It takes the length in the last stage
    run: cd /home/learner/lab/recursive-and-variadic-types && grep -q 's.length' strpipe.ts && echo ok
    expect: ok
  - name: It prints the length
    run: cd /home/learner/lab/recursive-and-variadic-types && node strpipe.ts
    expect: '5'
solution: |
  cd ~/lab/recursive-and-variadic-types
  cat > strpipe.ts <<'EOF'
  type Fn = (arg: any) => any

  type PipeResult<In, Fns extends readonly Fn[]> =
    Fns extends readonly [(arg: In) => infer Out, ...infer Rest extends readonly Fn[]]
      ? PipeResult<Out, Rest>
      : In

  function pipe<In, Fns extends readonly Fn[]>(
    input: In,
    ...fns: Fns
  ): PipeResult<In, Fns> {
    return fns.reduce((acc, fn) => fn(acc), input) as PipeResult<In, Fns>
  }

  const out = pipe(
    "hello",
    (s: string) => s.toUpperCase(),
    (s: string) => s.length,
  )
  console.log(out)
  EOF
  tsc --noEmit strpipe.ts
  node strpipe.ts
```
