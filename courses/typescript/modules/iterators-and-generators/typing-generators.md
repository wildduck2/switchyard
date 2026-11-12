---
id: typing-generators
title: "Typing generators"
summary: "The `Generator` type carries three parameters — `Generator<Y, R, N>` — and this lesson reads each: `Y` is what the generator yields, `R` is what it returns, and `N` is the type of the value you pass back into `next()`. You will see the compiler infer all three (and infer the yield type as a *union of literals*), annotate them by hand, use the `N` channel to feed a value into a paused generator, and watch `TS2322` reject a `yield` whose type does not match `Y`."
minutes: 27
objectives:
  - "Read the three parameters of `Generator<Y, R, N>`"
  - "Let the compiler infer the yield, return and next types"
  - "Annotate a generator's three type parameters explicitly"
  - "Pass a value into `next()` and read it as the result of `yield` through the `N` type"
  - "Recognise the `TS2322` a `yield` of the wrong type produces"
sources:
  - title: "TypeScript Handbook: Iterators and Generators"
    url: https://www.typescriptlang.org/docs/handbook/iterators-and-generators.html
  - title: "MDN: Generator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Generator
resources:
  - title: "TypeScript 3.6 release notes: Stricter Generators"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-6.html
    kind: reference
    note: "Where `Generator` gained its three type parameters and `yield` became strictly checked. The background for why `Generator<Y, R, N>` has the shape it does."
  - title: "MDN: yield"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/yield
    kind: docs
    note: "The `yield` expression evaluates to the value passed into the next `next(x)` — that `x` is the `N` type parameter. The runtime side of the two-way channel."
---

## Three parameters, three roles

A generator moves values in two directions, and it can end with a summary, so its type needs three parameters. `Generator<Y, R, N>`:

- **`Y`** — the **yield** type: what each `yield` produces and what `for...of` hands you.
- **`R`** — the **return** type: what the generator's `return` statement produces, the `value` of the `done: true` result.
- **`N`** — the **next** type: the type of the argument you pass to `next(x)`, which comes back *inside* the generator as the value of the `yield` expression.

You met the first two already — the yield type in lesson 3, the return type in lesson 4. The third, `N`, is the one that is easy to miss, because most generators never read a value back in.

## The compiler infers all three

Write a generator with no annotation and the compiler fills in all three parameters from the body. Emit declarations for two of them:

```console runnable
$ mkdir -p ~/lab/iterators-and-generators

$ cd ~/lab/iterators-and-generators

$ cat > inferred.ts <<'EOF'
function* parse(): Generator<string, number, void> {
  yield "a"
  yield "b"
  return 2
}

function* plain() {
  yield 1
  yield 2
}
EOF

$ tsc --declaration --emitDeclarationOnly inferred.ts

$ cat inferred.d.ts
declare function parse(): Generator<string, number, void>;
declare function plain(): Generator<1 | 2, void, unknown>;
```

`parse` kept the annotation you wrote. `plain` was inferred: `Generator<1 | 2, void, unknown>`. Read it parameter by parameter. The yield type is `1 | 2` — a **union of the literal types** it yields, not the wider `number`, because the compiler sees exactly which values leave it. The return type is `void` — `plain` has no `return`. And the next type defaults to `unknown`, because nothing in the body reads a value back from `yield`. That `unknown` is the compiler being honest: it has no evidence of what you intend to pass to `next()`, so it will not let you use the result of a bare `yield` as any particular type without a check.

```quiz
id: tg-three-params
question: "In `Generator<Y, R, N>`, what is `N`?"
options:
  - text: "The type of the value passed to `next(x)`, which becomes the result of the `yield` expression inside the generator"
    correct: true
  - "The number of values the generator yields"
  - "The type of the next generator in a `yield*` chain"
  - "A nullability flag"
explain: "`N` types the two-way channel: `const x = yield v` makes `x` the value handed in by the consumer's `next(x)` call. If you never read `yield`'s result, `N` is irrelevant and defaults to `unknown`."
```

## The next() channel, typed by N

`yield` is not only an output. The expression `const reply = yield "ask"` sends `"ask"` out *and* pauses; when the consumer calls `next("hello")`, that `"hello"` comes back as the value of the `yield` expression, so `reply` is `"hello"`. The `N` parameter is what types that incoming value. Annotate `N` as `string` and feed the generator:

```console runnable
$ cat > echo.ts <<'EOF'
function* echo(): Generator<string, void, string> {
  const reply = yield "ask"
  console.log("got reply:", reply)
  yield "ask again"
}

const g = echo()
console.log(g.next().value)
console.log(g.next("hello").value)
EOF

$ node echo.ts
ask
got reply: hello
ask again
```

Follow the handoff. The first `g.next()` runs `echo` up to `yield "ask"`, which emits `"ask"` (printed by the first `console.log`) and freezes. The second call, `g.next("hello")`, resumes the generator and hands `"hello"` back as the value of that `yield` — so `reply` is `"hello"`, the generator prints `got reply: hello`, and runs on to `yield "ask again"`, whose value the last `console.log` prints. Because `N` is `string`, the compiler types `reply` as `string` and would reject `g.next(42)`. (The argument to the *first* `next()` is always discarded — there is no paused `yield` yet to receive it.)

## The compiler checks every yield against Y

Annotating `Y` makes the compiler guarantee the generator only ever yields that type. A stray `yield` of the wrong type is rejected right at the `yield`:

```console runnable
$ cat > wrong.ts <<'EOF'
function* nums(): Generator<number, void, unknown> {
  yield 1
  yield "nope"
}
EOF

$ tsc --noEmit wrong.ts
wrong.ts(3,9): error TS2322: Type 'string' is not assignable to type 'number'.
```

`TS2322` points at line 3, column 9 — the `"nope"` — because `Y` is `number` and a string cannot be yielded. This is the same assignability error you have seen for variables and returns, now guarding the yield channel. With `Y` annotated, every value the generator produces is checked, so a consumer looping it can trust the element type completely.

## Which type to annotate a parameter with

You will not always write `Generator<...>`. When a function only needs to *advertise* that its result can be looped, the looser `Iterable<T>` is often the better annotation — it says "you can `for...of` this" and nothing more, leaving you free to return a generator, an array, or anything iterable. `Generator<Y, R, N>` is the precise type when the caller drives `next()` by hand, reads the return value, or feeds values in. Reach for `Iterable<T>` on a parameter or a public return type, and the full `Generator<...>` when the two-way or return channels matter.

```quiz
id: tg-infer-literal
question: "A generator's body is `yield 1; yield 2` with no annotation. What yield type does the compiler infer?"
options:
  - text: "`1 | 2` — a union of the literal types it yields"
    correct: true
  - "`number`"
  - "`unknown`"
  - "`[1, 2]`"
explain: "The compiler infers the yield type from exactly the values yielded, as a union of their literal types: `1 | 2`. It widens to `number` only if the yielded expressions are themselves typed `number`. The full inferred type here is `Generator<1 | 2, void, unknown>`."
```

```mistakes
- **Forgetting that `N` defaults to `unknown`.** In an unannotated generator, `const x = yield v` makes `x` type `unknown`, so you cannot use it without narrowing. Annotate the third parameter if you pass values to `next`.
- **Expecting the first `next(arg)` to be received.** The argument to the first `next()` is dropped — there is no suspended `yield` yet. Only the second and later `next(x)` calls deliver `x`.
- **Annotating a return type as `IterableIterator<T>` when you feed values in.** `IterableIterator<T>` has no `N` channel. Use `Generator<Y, R, N>` when the consumer calls `next(x)` with a meaningful `x`.
- **Over-annotating with `Generator` where `Iterable<T>` suffices.** If callers only `for...of` the result, `Iterable<T>` is the honest, flexible type. Save `Generator<...>` for when the return or next channels are used.
```

## Practice

```task
id: tg-annotate
title: Annotate a generator's three parameters
goal: |
  Work in `~/lab/iterators-and-generators`. Write `tagged.ts` with a generator explicitly typed `function* tagged(): Generator<string, number, void>` that yields `"a"` and `"b"`, then `return`s the number `2`. Spread its yielded values into an array and print it.

  The output must be exactly:

  ```
  [ 'a', 'b' ]
  ```

  Then emit a declaration file; the grader confirms the signature is preserved as `Generator<string, number, void>`.
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Write the full annotation after the parameter list: `: Generator<string, number, void>`.'
  - 'Yield the two strings, then `return 2`.'
  - 'Spread captures only the yielded values, so the array is `[ ''a'', ''b'' ]` — the return is not in it.'
checks:
  - name: It yields the two strings
    run: cd /home/learner/lab/iterators-and-generators && node tagged.ts
    expect: "[ 'a', 'b' ]"
  - name: The declaration preserves the three-parameter signature
    run: cd /home/learner/lab/iterators-and-generators && tsc --declaration --emitDeclarationOnly tagged.ts && grep -qE 'Generator<string, number, void>' tagged.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/iterators-and-generators
  cat > tagged.ts <<'EOF'
  function* tagged(): Generator<string, number, void> {
    yield "a"
    yield "b"
    return 2
  }

  console.log([...tagged()])
  EOF
  node tagged.ts
  tsc --declaration --emitDeclarationOnly tagged.ts
  cat tagged.d.ts
```

```task
id: tg-next-channel
title: Feed values through the next channel
goal: |
  Still in `~/lab/iterators-and-generators`, write `acc.ts` with a generator `function* runningTotal(): Generator<number, void, number>` that keeps a running total: it `yield`s the current total, then adds whatever number is passed back in through `next`. Start the total at `0`.

  Drive it with `const a = runningTotal()`, then print `a.next().value`, `a.next(5).value`, and `a.next(10).value`. The output must be exactly:

  ```
  0
  5
  15
  ```
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Loop `while (true)`: `const n = yield total` then `total = total + n`.'
  - 'The first `next()` gets the starting total `0`; its argument is ignored.'
  - 'Type the third parameter `number` so `n` is a `number`: `Generator<number, void, number>`.'
checks:
  - name: The running total advances with each pushed value
    run: cd /home/learner/lab/iterators-and-generators && node acc.ts
    expect: |
      0
      5
      15
  - name: It types the next channel as number
    run: cd /home/learner/lab/iterators-and-generators && grep -qE 'Generator<number, void, number>' acc.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/iterators-and-generators
  cat > acc.ts <<'EOF'
  function* runningTotal(): Generator<number, void, number> {
    let total = 0
    while (true) {
      const n = yield total
      total = total + n
    }
  }

  const a = runningTotal()
  console.log(a.next().value)
  console.log(a.next(5).value)
  console.log(a.next(10).value)
  EOF
  node acc.ts
```
