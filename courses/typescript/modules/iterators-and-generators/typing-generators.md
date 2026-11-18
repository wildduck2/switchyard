---
id: typing-generators
title: "Typing generators"
summary: "The `Generator` type has three type parameters, `Generator<Y, R, N>`, and this lesson reads each one. `Y` is what the generator yields, `R` is what it returns and `N` is the type of the value you pass back in with `next()`. You will see the compiler infer all three, including a yield type that is a union of literal types, and you will annotate them by hand. Then you use the `N` channel to send a value into a paused generator, and see `TS2322` reject a `yield` whose type does not match `Y`."
minutes: 27
objectives:
  - "Read the three parameters of `Generator<Y, R, N>`"
  - "Let the compiler infer the yield, return and next types"
  - "Annotate the three type parameters of a generator explicitly"
  - "Pass a value into `next()` and read it as the result of `yield` through the `N` type"
  - "Recognize the `TS2322` error that a `yield` of the wrong type produces"
sources:
  - title: "TypeScript Source: lib.es2015.generator.d.ts"
    url: https://github.com/microsoft/typescript-go/blob/main/internal/bundled/libs/lib.es2015.generator.d.ts
  - title: "MDN: Generator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Generator
resources:
  - title: "TypeScript Release Notes: TypeScript 3.6 (Stricter Generators)"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-6.html#stricter-generators
    kind: reference
    note: "The release that gave `Iterator` and `Generator` their three type parameters for the yielded, returned and `next` types. It shows the `Generator` interface and an example where `iter.next(123)` is an error once the `next` type is known."
  - title: "MDN: yield"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/yield
    kind: docs
    note: "The reference for the `yield` expression. The value of a `yield` expression is the argument passed to the `next()` call that resumes the generator, which is the value that the `N` type parameter describes."
---

## Three parameters, three roles

A generator moves values in two directions, and it can end with a summary, so its type needs three parameters. In `Generator<Y, R, N>`:

- `Y` is the yield type, the type of what each `yield` produces and what `for...of` gives you.
- `R` is the return type, the type of what the generator's `return` statement produces, which is the `value` of the `done: true` result.
- `N` is the next type, the type of the argument you pass to `next(x)`, which comes back inside the generator as the value of the `yield` expression.

You met the first two already, the yield type in the generator-functions lesson and the return value in the delegating-and-returning lesson. The third, `N`, is the one that is easy to miss, because most generators never read a value back in.

## The compiler infers all three

Write a generator with no annotation, and the compiler fills in all three parameters from the body. This file has one annotated generator and one without an annotation, and the declaration file shows the type of each:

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

`parse` kept the annotation you wrote. `plain` was inferred as `Generator<1 | 2, void, unknown>`. Read it one parameter at a time. The yield type is `1 | 2`, a union of the literal types it yields, not the wider `number`, because the compiler sees exactly which values leave it. The return type is `void`, because `plain` has no `return`. The next type is `unknown`, because nothing in the body reads a value back from `yield`, so the compiler has no information about what you might pass to `next()`. If the body did read it, as in `const x = yield 1`, `strict` would report `TS7057`, which says that the `yield` expression implicitly has the type `any` because the generator has no return type annotation.

```quiz
id: tg-three-params
question: "In `Generator<Y, R, N>`, what is `N`?"
options:
  - text: "The type of the value passed to `next(x)`, because that value becomes the result of the `yield` expression inside the generator"
    correct: true
  - "The number of values the generator yields, because `N` stands for a count"
  - "The type of the next generator in a `yield*` chain, because `N` stands for next generator"
  - "A flag for whether values can be `null`, because `N` stands for nullable"
explain: "`N` types the channel back into the generator. `const x = yield v` makes `x` the value that the consumer passed with `next(x)`. If the body never reads the result of `yield`, `N` does not matter, and the compiler infers `unknown` for it."
```

## The `next()` channel, typed by `N`

`yield` is not only an output. The expression `const reply = yield "ask"` sends `"ask"` out and pauses. When the consumer calls `next("hello")`, that `"hello"` comes back as the value of the `yield` expression, so `reply` is `"hello"`. The `N` parameter types that incoming value. Annotate `N` as `string` and send the generator a value:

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

Follow the values. The first `g.next()` runs `echo` up to `yield "ask"`, which sends out `"ask"` and pauses, and the first `console.log` prints `ask`. The second call, `g.next("hello")`, resumes the generator and passes `"hello"` back as the value of that `yield`, so `reply` is `"hello"`. The generator prints `got reply: hello` and runs on to `yield "ask again"`, whose value the last `console.log` prints. Because `N` is `string`, the compiler types `reply` as `string` and rejects `g.next(42)`. The argument to the first `next()` is always thrown away, because there is no paused `yield` yet to receive it.

## The compiler checks every `yield` against `Y`

Annotating `Y` makes the compiler check that the generator yields only that type. A `yield` of the wrong type is rejected at the value it yields:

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

`TS2322` points at line 3, column 9, the `"nope"`, because `Y` is `number` and a string cannot be yielded. It is the same assignability error you have seen for variables and return values, now applied to each `yield`. With `Y` annotated, every value the generator produces is checked, so a consumer that loops over it can trust the element type.

## When `Iterable<T>` is the better type

You will not always write `Generator<...>`. When a function only needs to promise that its result can be looped over, the looser `Iterable<T>` is often the better annotation. It says that you can use `for...of` on the value and nothing more, which leaves you free to return a generator, an array or anything else iterable. `Generator<Y, R, N>` is the precise type when the caller drives `next()` by hand, reads the return value or sends values in. Use `Iterable<T>` for a parameter or a public return type, and the full `Generator<...>` when the return value or the `next` channel matters.

```quiz
id: tg-infer-literal
question: "A generator's body is `yield 1; yield 2` with no annotation. What yield type does the compiler infer?"
options:
  - text: "`1 | 2`, because the compiler builds a union of the literal types it yields"
    correct: true
  - "`number`, because numeric literals always widen to `number`"
  - "`unknown`, because nothing annotates the generator"
  - "`[1, 2]`, because the values come out in order"
explain: "The compiler infers the yield type from the values yielded, as a union of their literal types, `1 | 2`. A `yield n` with `n: number`, as in the generator-functions lesson, gives `number` instead. The full inferred type here is `Generator<1 | 2, void, unknown>`."
```

```mistakes
- **Reading the result of `yield` in a generator with no annotation.** Under `strict`, `const x = yield v` in an unannotated generator is error `TS7057`, because the compiler cannot know what `next()` will receive and would have to use `any`. Annotate the return type, such as `Generator<number, void, number>`, if you pass values to `next`.
- **Expecting the first `next(arg)` to be received.** The argument to the first `next()` is dropped, because there is no paused `yield` yet. Only the second and later `next(x)` calls deliver `x`.
- **Passing the wrong type to `next`.** With `N` set to `string`, `g.next(42)` is error `TS2345`. The message says that `[42]` is not assignable to `[] | [string]`, because `next` takes either no argument or one `string`.
- **Writing `Generator` where `Iterable<T>` is enough.** If callers only use `for...of` on the result, `Iterable<T>` is the accurate and flexible type. Keep `Generator<...>` for when the return value or the `next` channel is used.
```

## Practice

```task
id: tg-annotate
title: Annotate a generator's three parameters
goal: |
  Work in `~/lab/iterators-and-generators`. Write `tagged.ts` with two parts:

  - A generator with the explicit type `function* tagged(): Generator<string, number, void>` that yields `"a"` and `"b"`, then ends with `return 2`.
  - A `console.log` that prints `tagged()` spread into an array.

  The output of `node tagged.ts` must be exactly:

  ```
  [ 'a', 'b' ]
  ```

  A second check runs `tsc --declaration --emitDeclarationOnly tagged.ts` and looks for `Generator<string, number, void>` in `tagged.d.ts`.
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Write the full annotation after the parameter list, as `: Generator<string, number, void>`.'
  - 'Yield the two strings, then `return 2`.'
  - 'Spread collects only the yielded values, so the array is `[ ''a'', ''b'' ]` and the return value is not in it.'
checks:
  - name: It yields the two strings
    run: cd /home/learner/lab/iterators-and-generators && node tagged.ts
    expect: "[ 'a', 'b' ]"
  - name: The declaration keeps the three type parameters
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
  Work in `~/lab/iterators-and-generators`. Write `acc.ts` with two parts:

  - A generator `function* runningTotal(): Generator<number, void, number>` that keeps a running total, starting at `0`. In a loop, it yields the current total, then adds the number passed back in through `next`.
  - The generator object `const a = runningTotal()`, and three `console.log` calls that print `a.next().value`, `a.next(5).value` and `a.next(10).value`.

  The output of `node acc.ts` must be exactly:

  ```
  0
  5
  15
  ```

  A second check looks for `Generator<number, void, number>` in `acc.ts`.
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Loop with `while (true)`, and inside it write `const n = yield total` and then `total = total + n`.'
  - 'The first `next()` gets the starting total `0`, and any argument it has is ignored.'
  - 'Give the third parameter the type `number` so that `n` is a `number`, as in `Generator<number, void, number>`.'
checks:
  - name: The running total grows with each value sent in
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
