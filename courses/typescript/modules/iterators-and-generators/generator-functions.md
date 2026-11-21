---
id: generator-functions
title: "Generator functions"
summary: "Writing an iterator by hand is tedious, and a generator writes it for you. A `function*` declares a generator, and each `yield` produces one value and pauses the function where it stands. Calling the function returns an object that is both an iterator and an iterable. This lesson shows a generator taking turns with the code that consumes it, and rewrites the hand-built range as a five-line generator. It builds an endless sequence that is safe because it is lazy, and reads the `Generator<number, void, unknown>` type that the compiler infers."
minutes: 26
objectives:
  - "Declare a generator with `function*` and produce values with `yield`"
  - "See that a generator runs lazily, resuming only when the consumer pulls"
  - "Use a generator object as both an iterator and an iterable"
  - "Build an infinite sequence that is safe because values are produced on demand"
  - "Read the `Generator<Y, R, N>` type that the compiler infers for a generator"
sources:
  - title: "MDN: function*"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/function*
  - title: "MDN: yield"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/yield
  - title: "TypeScript Release Notes: TypeScript 3.6 (Stricter Generators)"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-6.html#stricter-generators
resources:
  - title: "MDN: Generator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Generator
    kind: docs
    note: "The page for the object that a generator function returns. It conforms to both the iterable and the iterator protocols, it is a subclass of `Iterator`, and its methods are `next`, `return` and `throw`."
  - title: "MDN: Iteration Protocols (Defining an Iterable with a Generator)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Iteration_protocols#defining_an_iterable_with_a_generator
    kind: reference
    note: "Two short generators, one that walks an array and one endless `idMaker` with `while (true)`, each driven by hand with `next()`. They match the range and the endless counter in this lesson."
---

## The function that pauses

The-iterator-protocol lesson built an iterator object with a hand-written `next()`, a closure variable for memory and an explicit `done` case. A *generator* turns all of that into ordinary code. You write `function*`, with the star, and inside it you `yield` a value whenever you want to produce one. Each `yield` gives that value to the consumer and pauses the function at that point. The next pull resumes it on the following line, with every local variable as it was.

Calling a generator function does not run its body. It returns a *generator object*, which is an iterator because it has `next()`, and is also iterable because it has a `[Symbol.iterator]` method that returns the object itself. So you can drive it with `next()`, loop over it with `for...of` or spread it, which are all the things from the last two lessons, with no extra code.

## Watch it interleave

The pause is what makes a generator work, and the easiest way to see it is to print from inside the generator and from the loop. The two take turns:

```console runnable
$ mkdir -p ~/lab/iterators-and-generators

$ cd ~/lab/iterators-and-generators

$ cat > steps.ts <<'EOF'
function* steps() {
  console.log("-> before 1")
  yield 1
  console.log("-> before 2")
  yield 2
  console.log("-> before 3")
  yield 3
}

for (const n of steps()) {
  console.log("got", n)
}
EOF

$ node steps.ts
-> before 1
got 1
-> before 2
got 2
-> before 3
got 3
```

Read the order from top to bottom. The loop asked for a value, so the generator ran until the first `yield`. It printed `-> before 1`, gave out `1` and stopped there. The loop printed `got 1` and asked again, and only then did the generator resume, print `-> before 2` and yield `2`. The same pattern produced the last two pairs of lines. The function's code and the loop's code take turns because `yield` suspends the function in the middle of its body and the next pull resumes it. There is no closure variable and no `done` case to write, because the paused function remembers its own state.

```quiz
id: gf-star
question: "What does calling a `function*` do?"
options:
  - text: "It returns a generator object without running the body, because the body runs only as you pull values"
    correct: true
  - "It runs the whole body at once and returns the last yielded value, because a call always runs the body"
  - "It returns an array of all the yielded values, because `yield` collects them"
  - "It throws unless you call it with `new`, because a generator is a constructor"
explain: "Calling a generator function returns a generator object and runs none of the body yet. Each `next()` call, or each step of a `for...of` loop, resumes the body until the next `yield` or the end. That lazy execution, driven by the consumer's pulls, is what makes generators different from ordinary functions."
```

## The range as a generator

Here is the hand-written range iterator from the-iterator-protocol lesson, as a generator. The `for` loop and `yield` replace the `next()` method, the `done` case and the closure variable:

```console runnable
$ cat > range.ts <<'EOF'
function* range(start: number, end: number) {
  for (let n = start; n <= end; n = n + 1) {
    yield n
  }
}

console.log([...range(1, 5)])

for (const n of range(10, 12)) {
  console.log(n)
}
EOF

$ node range.ts
[ 1, 2, 3, 4, 5 ]
10
11
12
```

Spreading `[...range(1, 5)]` drove the generator to the end and collected `1` through `5` into the array on the first line. The separate `for...of` over `range(10, 12)` made a new generator object and walked it, printing `10`, `11` and `12`. A generator object can be used only once, so each call starts a new one. The body is plain step-by-step code. `yield` is the only new thing, and it does the work that `{ value, done }` did by hand.

## Infinite, and still safe

Because a generator runs only when pulled, it can describe a sequence with no end and never hang. You stop pulling when you have enough. Here is an endless counter:

```console runnable
$ cat > naturals.ts <<'EOF'
function* naturals() {
  let n = 1
  while (true) {
    yield n
    n = n + 1
  }
}

const nats = naturals()
console.log(nats.next().value)
console.log(nats.next().value)
console.log(nats.next().value)
EOF

$ node naturals.ts
1
2
3
```

`while (true)` would spin forever in an ordinary function. In a generator it is fine, because each `yield n` pauses, and the loop moves on only when you call `next()`. Three `next()` calls give three values, and the generator stays paused at its `yield` until a fourth call asks for the next one. Do not spread `[...naturals()]` or loop over it with `for...of` without a `break`, because that would pull forever. Reading `.value` from the result takes the yielded value and ignores `done`.

## The type the compiler infers

You wrote no return type on `range`, but the compiler worked one out. Emit the declaration file to see it:

```console runnable
$ cat > gen-type.ts <<'EOF'
function* range(start: number, end: number) {
  for (let n = start; n <= end; n = n + 1) {
    yield n
  }
}
EOF

$ tsc --declaration --emitDeclarationOnly gen-type.ts

$ cat gen-type.d.ts
declare function range(start: number, end: number): Generator<number, void, unknown>;
```

The `tsc` command prints nothing and writes `gen-type.d.ts`, and `cat` shows its one line. The return type is `Generator<number, void, unknown>`. The compiler read the `yield n` and inferred the first type parameter, the yield type, as `number`. The other two, `void` and `unknown`, are the return type and the type of the argument to `next()`, and the typing-generators lesson reads all three. For now, the point is that the compiler types a generator from its `yield` expressions, and a `Generator<number, ...>` is an `Iterable<number>`, which is why `for...of` and spread accept it.

```quiz
id: gf-infinite
question: "Why can a generator with `while (true) { yield n; n++ }` be used safely?"
options:
  - text: "It produces values lazily, because the loop moves on only when the consumer pulls, so you take as many as you want and stop"
    correct: true
  - "The compiler rewrites it as a finite loop, because it detects `while (true)`"
  - "`yield` stops after 1000 values, because generators have a built-in limit"
  - "It is not safe, because a `while (true)` loop always hangs"
explain: "A generator runs only when pulled. `while (true)` yields one value per `next()` and pauses, so an endless sequence costs nothing until you ask for a value. It is unsafe only if you try to consume all of it, by spreading it or looping over it without a `break`."
```

```mistakes
- **Forgetting the `*`.** `function foo()` is an ordinary function, and `function* foo()` is a generator. Without the star, `tsc` reports `TS1163`, a `yield` expression is only allowed in a generator body, and `node` refuses to run the file with a syntax error.
- **Expecting the body to run on call.** Calling a generator returns a paused generator object and runs nothing. Side effects inside it do not happen until you pull the first value.
- **Reusing a used-up generator.** A generator object can be used only once. After a `for...of` loop runs it to the end, a second loop over the same object yields nothing. Call the function again for a new one.
- **Spreading an infinite generator.** `[...naturals()]`, or a `for...of` loop with no `break`, pulls forever. Limit it with a `break`, or with the `take` helper, as in `[...naturals().take(3)]`.
```

## Practice

```task
id: gf-count-up
title: A counting generator
goal: |
  Work in `~/lab/iterators-and-generators`. Write `countup.ts` with two parts:

  - A generator `function* countUp(n: number)` that yields the numbers from `1` to `n`.
  - A `console.log` that prints `countUp(5)` spread into an array.

  The output of `node countup.ts` must be exactly:

  ```
  [ 1, 2, 3, 4, 5 ]
  ```

  A second check looks for `function* countUp` in `countup.ts`.
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Declare it with the star, as `function* countUp(n: number)`.'
  - 'A `for` loop from `1` to `n` with `yield i` inside is enough.'
  - 'Spread the generator with `console.log([...countUp(5)])`.'
checks:
  - name: It yields 1 through 5
    run: cd /home/learner/lab/iterators-and-generators && node countup.ts
    expect: "[ 1, 2, 3, 4, 5 ]"
  - name: It is a generator function
    run: cd /home/learner/lab/iterators-and-generators && grep -qE 'function\* countUp' countup.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/iterators-and-generators
  cat > countup.ts <<'EOF'
  function* countUp(n: number) {
    for (let i = 1; i <= n; i = i + 1) {
      yield i
    }
  }

  console.log([...countUp(5)])
  EOF
  node countup.ts
```

```task
id: gf-take-infinite
title: Take from an infinite generator
goal: |
  Work in `~/lab/iterators-and-generators`. Write `powers.ts` with two parts:

  - An infinite generator `function* powersOfTwo()` that starts at `1` and doubles the value after each `yield`, forever.
  - A `for...of` loop with a counter that prints each value on its own line and uses `break` after the fifth.

  The output of `node powers.ts` must be exactly:

  ```
  1
  2
  4
  8
  16
  ```

  A second check looks for `function* powersOfTwo` and `break` in `powers.ts`.
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Use `while (true) { yield value; value = value * 2 }`, which is safe because it is lazy.'
  - 'Count the values in the loop, and `break` once you have printed five.'
  - 'Never spread an infinite generator. Always limit how many values you pull.'
checks:
  - name: It prints the first five powers of two
    run: cd /home/learner/lab/iterators-and-generators && node powers.ts
    expect: |
      1
      2
      4
      8
      16
  - name: It defines an infinite generator and breaks out
    run: cd /home/learner/lab/iterators-and-generators && grep -qE 'function\* powersOfTwo' powers.ts && grep -qE 'break' powers.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/iterators-and-generators
  cat > powers.ts <<'EOF'
  function* powersOfTwo() {
    let value = 1
    while (true) {
      yield value
      value = value * 2
    }
  }

  let taken = 0
  for (const p of powersOfTwo()) {
    console.log(p)
    taken = taken + 1
    if (taken === 5) break
  }
  EOF
  node powers.ts
```
