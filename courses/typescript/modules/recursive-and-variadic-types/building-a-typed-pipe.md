---
id: building-a-typed-pipe
title: "Building a typed pipe"
summary: "A `pipe` passes a value through a chain of functions, and each function's output becomes the next one's input. A good type for it lets the compiler work out the final result type on its own: a recursive conditional type walks the tuple of functions and uses `infer` to take each stage's output and pass it in as the next stage's input. This last lesson of the module combines variadic tuples, a recursive conditional type and `infer` into a working `pipe`, confirms the computed output type with the error probe and shows a mismatched chain that this simple version does not catch."
minutes: 28
objectives:
  - "Write a `pipe(input, ...fns)` that threads a value through a chain of functions"
  - "Type the functions as a variadic tuple `Fns extends readonly Fn[]`"
  - "Compute the result type with a recursive conditional type that `infer`s each stage"
  - "Confirm the computed output type with the assignability probe"
  - "Know the limit of this simple pipe, which computes the result but does not check that each stage accepts the previous output"
sources:
  - title: "TypeScript 4.0 release notes: Variadic Tuple Types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-0.html#variadic-tuple-types
  - title: "TypeScript Handbook: Conditional Types - Inferring Within Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html#inferring-within-conditional-types
resources:
  - title: "TypeScript 4.1 release notes: Recursive conditional types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-1.html#recursive-conditional-types
    kind: reference
    note: "The release that allowed a conditional type to refer to itself in a branch, which `PipeResult` needs to walk the function tuple one stage at a time."
  - title: "MDN: Array.prototype.reduce()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/reduce
    kind: docs
    note: "The reference for `reduce`. At runtime, the pipe is a single `reduce` that calls each function on the accumulated value."
---

## Threading a value through a chain

A `pipe` takes a starting value and a list of functions and runs the value through each function in turn, so the first function's output is the second function's input, and so on. At runtime, that is a one-line `reduce`. The type is the harder part, because the compiler has to work out on its own what type comes out at the end.

Here is the whole program. Read the runtime code first, `fns.reduce((acc, fn) => fn(acc), input)`, and then the types above it:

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

The value `5` goes in. `n + 1` makes `6`, `` `#${n}` `` makes the string `"#6"` and `s.length` makes `2`, so the program prints `2`. The runtime code is a plain reduction, and the rest is the compiler computing the output type.

The `as PipeResult<In, Fns>` after `reduce` is needed. `reduce` returns the type of its starting value, `In`, and the compiler cannot prove that `In` is `PipeResult<In, Fns>`, so without the assertion the `return` line fails with `Type 'In' is not assignable to type 'PipeResult<In, Fns>'`.

## How the result type is computed

`PipeResult<In, Fns>` is a recursive conditional type that walks the function tuple one stage at a time:

```text
type PipeResult<In, Fns extends readonly Fn[]> =
  Fns extends readonly [(arg: In) => infer Out, ...infer Rest extends readonly Fn[]]
    ? PipeResult<Out, Rest>
    : In
```

Read the pattern on the second line. It asks whether `Fns` is a tuple whose first element is a function that takes the current input `In` and returns some `infer Out`, followed by the remaining functions as `infer Rest`. If it is, the type recurses with `Out` as the new input and `Rest` as the remaining functions, so the output of this stage becomes the input of the next. If it is not, which normally means that the tuple is empty, the type stops and returns `In`, which by then is the type after the last function ran.

Trace the example. It starts with `In = number`. The first function returns `number`, so the type recurses with `number`. The second returns `string`, so it recurses with `string`. The third, `s.length`, returns `number`, so it recurses with `number`. No functions are left, so the result is `number`. To read that type from the compiler, copy `pipe.ts`, add a line that assigns `out` to a `string` and let the error name the type:

```console runnable
$ cp pipe.ts reveal.ts

$ printf '\nconst check: string = out\n' >> reveal.ts

$ tsc --noEmit reveal.ts
reveal.ts(23,7): error TS2322: Type 'number' is not assignable to type 'string'.
```

`printf` added an empty line and the probe, so the probe is line 23 of `reveal.ts`. The error says that `out` is `number`, as the trace predicted. Nobody wrote the pipe's final type by hand. The recursive conditional type derived it from the chain of functions.

```quiz
id: tp-infer-role
question: "In `Fns extends readonly [(arg: In) => infer Out, ...infer Rest] ? PipeResult<Out, Rest> : In`, what does `infer Out` capture?"
options:
  - text: "The return type of the first function in the remaining tuple, which becomes the next stage's input"
    correct: true
  - "The argument type of the first function, because `Out` sits next to `arg`"
  - "The entire function tuple, because `infer` matches the whole pattern"
  - "The number of functions left, because the recursion counts down"
explain: "`infer Out` binds the return type of the current first function. The recursion then passes that `Out` in as the new `In`, so each stage's output becomes the next stage's input, in the same way that the value flows at runtime."
```

```quiz
id: tp-base-case
question: "What is the base case of `PipeResult`, the `: In` branch?"
options:
  - text: "When no functions remain, the result is the current `In`, which is the type after the last function ran"
    correct: true
  - "When the first function returns `never`, because `never` ends the recursion"
  - "When `In` is `any`, because `any` stops the pattern from matching"
  - "There is no base case, so the type recurses until `TS2589`"
explain: "When `Fns` no longer matches `[firstFn, ...rest]`, because the tuple is empty, the conditional takes the `: In` branch and returns the accumulated input type. `In` was updated at every step, so it is the final output type."
```

## What this pipe does not check

`PipeResult` computes the output of a chain whose stages fit together, but it does not check that they fit. Give the second stage a `string` parameter while the first stage returns a `number`:

```console runnable
$ cat > mismatch.ts <<'EOF'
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
  (s: string) => s.toUpperCase(),
)
const check: string = out
EOF

$ tsc --noEmit mismatch.ts
mismatch.ts(20,7): error TS2322: Type 'number' is not assignable to type 'string'.
```

The only error is the probe on line 20. The call to `pipe` compiled, although its second stage cannot accept the first stage's output. Each stage only has to be assignable to `Fn`, and the `any` parameter of `Fn` accepts any function with one parameter. The probe shows that `PipeResult` computed `number`, the output of the first stage. With `In = number`, the pattern `(arg: In) => infer Out` did not match `(s: string) => string`, so the recursion stopped early and returned the current `In`. At runtime, this chain throws `TypeError: s.toUpperCase is not a function`, because the number `6` has no `toUpperCase` method. To catch the mismatch at compile time, you need a more elaborate type that checks each pair of neighboring stages.

```mistakes
- **Expecting this pipe to catch a type mismatch between stages.** It does not, as `mismatch.ts` showed. The pattern stops matching, the recursion ends early, and you get a result type that can be wrong, with no error on the call. This version computes the output of a chain whose stages fit together.
- **Using `Fn = (arg: unknown) => unknown` as the constraint.** A stage such as `(n: number) => n + 1` is not assignable to `(arg: unknown) => unknown`, because `unknown` is not assignable to `number`, so every typed stage fails with `TS2345`. The `any` parameter in `Fn` lets each stage declare its own input type.
- **Forgetting the `extends readonly Fn[]` on the `infer Rest`.** Without the constraint, `Rest` is only known to be `unknown[]`, and the recursive call `PipeResult<Out, Rest>` fails with `TS2344: Type 'Rest' does not satisfy the constraint 'readonly Fn[]'`. Constrain the inferred rest to the tuple type that the recursion expects.
- **Trusting the assertion on the `reduce` result.** Nothing checks `as PipeResult<In, Fns>`. It is correct only because the reduction applies each function in order. Keep the runtime code in step with the type, because the compiler trusts the assertion.
```

## Practice

```task
id: tp-numeric-pipe
title: Build the pipe and run a numeric chain
goal: |
  Work in `~/lab/recursive-and-variadic-types`. Write `numpipe.ts` with the full `Fn`, `PipeResult` and `pipe` definitions from the lesson. Then pass `3` through two functions, one that doubles it and one that adds one, and print the result:

  ```
  7
  ```

  `3 * 2` is `6`, and `6 + 1` is `7`. The pipe computes the output type as `number`, and the program prints the value.
setup: |
  mkdir -p /home/learner/lab/recursive-and-variadic-types
hints:
  - 'Copy the `type Fn`, `type PipeResult` and `function pipe` definitions exactly from the lesson.'
  - 'Call `pipe(3, (n: number) => n * 2, (n: number) => n + 1)`.'
  - 'Each stage function annotates its own parameter type, such as `(n: number)`.'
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
  Still in `~/lab/recursive-and-variadic-types`, write `strpipe.ts` with the same `Fn`, `PipeResult` and `pipe`. Pass the string `"hello"` through two stages, one that upper-cases it and one that takes its length, and print the result:

  ```
  5
  ```

  The chain starts as `string` and ends as `number`. The pipe follows the type through the change, as the value changes at runtime.
setup: |
  mkdir -p /home/learner/lab/recursive-and-variadic-types
hints:
  - 'Reuse the full pipe definitions; only the chain changes.'
  - 'Call `pipe("hello", (s: string) => s.toUpperCase(), (s: string) => s.length)`.'
  - 'The first stage returns a `string`, and the second returns a `number`.'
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
