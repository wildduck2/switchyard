---
id: generator-functions
title: "Generator functions"
summary: "Writing an iterator by hand is tedious; a generator writes it for you. A `function*` declares a generator, each `yield` produces one value and pauses the function where it stands, and calling the function hands back an object that is both an iterator and iterable. This lesson watches a generator interleave its own code with the consumer's, rewrites the hand-rolled range as three lines, builds an endless sequence that is safe because it is lazy, and reads the `Generator<number, void, unknown>` type the compiler infers."
minutes: 26
objectives:
  - "Declare a generator with `function*` and produce values with `yield`"
  - "See that a generator runs lazily, resuming only when the consumer pulls"
  - "Use a generator object as both an iterator and an iterable"
  - "Build an infinite sequence that is safe because values are produced on demand"
  - "Read the `Generator<Y, R, N>` type the compiler infers for a generator"
sources:
  - title: "MDN: function*"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/function*
  - title: "MDN: yield"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/yield
resources:
  - title: "MDN: Generator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Generator
    kind: docs
    note: "The object a generator function returns — its `next`, `return` and `throw`, and the fact that it is its own iterable. The runtime companion to this lesson."
  - title: "TypeScript Handbook: Iterators and Generators"
    url: https://www.typescriptlang.org/docs/handbook/iterators-and-generators.html
    kind: reference
    note: "How the compiler types a `function*` and the `yield` inside it. Read it alongside the declaration this lesson emits."
---

## The function that pauses

The last lesson built an iterator object with a hand-written `next()`, a closure variable for memory, and an explicit `done` case. A **generator** collapses all of that into ordinary-looking code. You write `function*` — with the star — and inside it, `yield` a value whenever you want to produce one. Each `yield` hands that value to the consumer and *pauses the function right there*; the next pull resumes it on the following line, with every local variable exactly as it was.

Calling a generator function does not run its body. It returns a **generator object**, which is an iterator (it has `next()`) and is also iterable (it has `[Symbol.iterator]`, returning itself). So you can drive it with `next()`, or loop it with `for...of`, or spread it — all the things from the last two lessons, for free.

## Watch it interleave

The pause is the whole idea, and the easiest way to see it is to print from inside the generator and from the loop. The two take turns:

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

Read the order top to bottom. The loop asked for a value, so the generator ran until the first `yield` — printing `-> before 1`, then handing out `1`, where it **froze**. The loop printed `got 1` and asked again; only then did the generator wake up, print `-> before 2`, and yield `2`. The function's code and the loop's code interleave because `yield` suspends the function mid-execution and the next pull resumes it. No closure variable, no `done` bookkeeping — the pause remembers everything.

```quiz
id: gf-star
question: "What does calling a `function*` do?"
options:
  - text: "Returns a generator object without running the body; the body runs as you pull values"
    correct: true
  - "Runs the whole body immediately and returns the last yielded value"
  - "Returns an array of all the yielded values"
  - "Throws unless you call it with `new`"
explain: "Calling a generator function returns a generator object and runs none of the body yet. Each `next()` (or each `for...of` step) resumes the body until the next `yield` or the end. That lazy, pull-driven execution is what makes generators different from ordinary functions."
```

## The range, three lines shorter

Here is the hand-written range iterator from the last lesson, as a generator. The `for` loop and `yield` replace the whole `next()`/`done`/closure apparatus:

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

Spreading `[...range(1, 5)]` drove the generator to the end and collected `1` through `5`. A separate `for...of range(10, 12)` made a *new* generator object and walked it — generators are single-use, so each call starts a fresh one. The body is plain imperative code; `yield` is the only new thing, and it does the work that `{ value, done }` did by hand.

## Infinite, and still safe

Because a generator only runs when pulled, it can describe a sequence with **no end** and never hang — you just stop pulling. An endless counter:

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

`while (true)` would spin forever in an ordinary function. In a generator it is fine: each `yield n` pauses, and the loop only advances when you call `next()`. Three `next()` calls, three values, and the generator is still sitting paused at the fourth `yield`, waiting. (Do not `[...naturals()]` or `for...of` it without a `break` — *that* would pull forever.) Reading `.value` off the result is the shortcut for grabbing just the yielded value and ignoring `done`.

## The type the compiler infers

You wrote no type annotation on `range`, but the compiler worked one out. Emit the declaration:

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

The return type is `Generator<number, void, unknown>`. The compiler read the `yield n` and inferred the first parameter — the **yield** type — as `number`. The other two, `void` and `unknown`, are the return type and the next-argument type; the last lesson of this module reads all three. For now, the point is that a generator is typed automatically from its `yield`s, and `Generator<number, ...>` is an `Iterable<number>`, which is why `for...of` and spread accept it.

```quiz
id: gf-infinite
question: "Why can a generator with `while (true) { yield n; n++ }` be used safely?"
options:
  - text: "It produces values lazily — the loop only advances when the consumer pulls, so you take as many as you want and stop"
    correct: true
  - "The compiler rewrites it to a finite loop"
  - "`yield` has a built-in limit of 1000 values"
  - "It is not safe; it always hangs"
explain: "A generator runs only when pulled. `while (true)` yields one value per `next()` and pauses, so an endless sequence costs nothing until you ask for a value. It is unsafe only if you try to consume all of it at once — spreading or looping it without a `break`."
```

```mistakes
- **Forgetting the `*`.** `function foo()` is an ordinary function; `function* foo()` is a generator. Without the star, `yield` is a syntax error and the function returns a plain value.
- **Expecting the body to run on call.** Calling a generator returns a paused generator object and runs nothing. Side effects inside it do not happen until you pull the first value.
- **Reusing a spent generator.** A generator object is single-use. After a `for...of` drains it, a second loop over the *same* object yields nothing. Call the function again for a fresh one.
- **Spreading an infinite generator.** `[...naturals()]` or a `break`-less `for...of` pulls forever. Bound it — `take` a count, or `break` out of the loop.
```

## Practice

```task
id: gf-count-up
title: A counting generator
goal: |
  Work in `~/lab/iterators-and-generators`. Write `countup.ts` with a generator `function* countUp(n: number)` that yields `1, 2, ... n`. Spread `countUp(5)` into an array and print it.

  The output must be exactly:

  ```
  [ 1, 2, 3, 4, 5 ]
  ```
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Declare it with the star: `function* countUp(n: number)`.'
  - 'A `for` loop from `1` to `n` with `yield i` inside is enough.'
  - 'Spread the generator: `console.log([...countUp(5)])`.'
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
  Still in `~/lab/iterators-and-generators`, write `powers.ts` with an infinite generator `function* powersOfTwo()` that yields `1, 2, 4, 8, 16, ...` forever (start at `1`, double each time). Then pull only the first five with a `for...of` loop and a counter that `break`s after five, printing each on its own line.

  The output must be exactly:

  ```
  1
  2
  4
  8
  16
  ```
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Use `while (true) { yield value; value = value * 2 }` — safe because it is lazy.'
  - 'Count in the loop; `if (++taken > 5) break` (or break once you have five).'
  - 'Never spread an infinite generator — always bound how many you pull.'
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
