---
id: consuming-iterables
title: "Consuming iterables"
summary: "You have built iterables; now drive them. Every consumer in JavaScript that walks a sequence — `for...of`, the spread `...`, array destructuring, `Array.from`, and spreading into a function call — speaks the same iterable protocol, so all of them work on your generators and classes exactly as they do on arrays. This lesson uses each against a `Set` and a generator, draws the sharp line between `for...of` (values of an iterable) and `for...in` (keys of an object), and settles when to reach for which."
minutes: 25
objectives:
  - "Walk any iterable with `for...of`"
  - "Spread an iterable into an array and into a function call"
  - "Pull values positionally with array destructuring, including a rest element"
  - "Collect an iterable with `Array.from`, with and without a map function"
  - "Tell `for...of` (iterable values) from `for...in` (object keys)"
sources:
  - title: "MDN: for...of"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/for...of
  - title: "MDN: Spread syntax"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Spread_syntax
resources:
  - title: "MDN: Destructuring assignment"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Destructuring_assignment
    kind: docs
    note: "Array destructuring drives an iterator too — the `[a, b, ...rest]` form in this lesson. The reference for the positional-pull syntax."
  - title: "MDN: Array.from()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/from
    kind: reference
    note: "Turns any iterable (or array-like) into a real array, with an optional map function. The eager counterpart to spread."
---

## One protocol, many consumers

The payoff of the iterable protocol is that you learn the consumers once and they work on everything. `for...of`, spread, destructuring and `Array.from` all do the same thing under the hood — call `[Symbol.iterator]()` and pull `next()` until `done` — so a generator, a `Set`, a `Map`, a string and an array are all equally valid inputs. Here are three consumers against one `Set`:

```console runnable
$ mkdir -p ~/lab/iterators-and-generators

$ cd ~/lab/iterators-and-generators

$ cat > consume.ts <<'EOF'
const unique = new Set([3, 1, 3, 2])

for (const n of unique) {
  console.log(n)
}

const arr = [...unique]
console.log(arr)
console.log(Math.max(...unique))
EOF

$ node consume.ts
3
1
2
[ 3, 1, 2 ]
3
```

`for...of` walked the `Set`'s values (duplicates already dropped, insertion order kept). The spread `[...unique]` collected those same values into a real array. And `Math.max(...unique)` spread the `Set` straight into a function call — `Math.max` received `3, 1, 2` as separate arguments and returned `3`. None of these is array-specific; they ask only for the iterable protocol, which the `Set` has.

## Destructuring pulls positionally

Array destructuring is a consumer too. `const [a, b] = iterable` calls the iterator and takes the first values in order — and a rest element `...rest` collects everything left into an array. It works on any iterable, including a single-use generator:

```console runnable
$ cat > destructure.ts <<'EOF'
function* three() {
  yield "a"
  yield "b"
  yield "c"
}

const [first, second] = three()
console.log(first, second)

const [head, ...rest] = [10, 20, 30, 40]
console.log(head, rest)
EOF

$ node destructure.ts
a b
10 [ 20, 30, 40 ]
```

`const [first, second] = three()` drove the generator exactly twice — `first` is `"a"`, `second` is `"b"`, and the third value was never pulled. The `[head, ...rest]` form took `10` as `head` and gathered `20, 30, 40` into `rest`. Destructuring is how you grab the front of a sequence by position without a loop.

## Array.from, the eager collector

Spread and `Array.from` both turn an iterable into an array; `Array.from` adds a second trick — an optional map function applied as it collects, so you skip a separate `.map()`:

```console runnable
$ cat > arrayfrom.ts <<'EOF'
const set = new Set([1, 2, 3])
console.log(Array.from(set))
console.log(Array.from(set, (n) => n * 10))
console.log(Array.from("hi"))
EOF

$ node arrayfrom.ts
[ 1, 2, 3 ]
[ 10, 20, 30 ]
[ 'h', 'i' ]
```

`Array.from(set)` is the same result as `[...set]`. `Array.from(set, (n) => n * 10)` mapped each value while building the array — `[ 10, 20, 30 ]` in one pass. And `Array.from("hi")` split a string into its characters, because a string is iterable. Use `Array.from` with a map function when you would otherwise spread and immediately `.map`; use spread when you just want the values.

```quiz
id: ci-spread-call
question: "`Math.max(...mySet)` where `mySet` is a `Set<number>`. Why does this work?"
options:
  - text: "Spread drives the Set's iterator and passes its values as separate arguments to `Math.max`"
    correct: true
  - "`Math.max` has special support for Sets"
  - "A Set is secretly an array"
  - "It does not work — `Math.max` needs an array"
explain: "Spread in a function call works on any iterable, not just arrays. It pulls the Set's values and passes them as individual arguments. `Math.max` then compares them normally."
```

## for...of versus for...in

The two loops look alike and do opposite things. `for...of` walks the **values** of an iterable. `for...in` walks the **keys** of an object — and over an array that means the string indices, not the elements:

```console runnable
$ cat > loops.ts <<'EOF'
const letters = ["a", "b", "c"]

for (const i in letters) {
  console.log(i)
}

for (const l of letters) {
  console.log(l)
}
EOF

$ node loops.ts
0
1
2
a
b
c
```

`for...in` printed `0`, `1`, `2` — the array's property keys, as strings. `for...of` printed `a`, `b`, `c` — the values. `for...in` is for enumerating an object's own (and inherited) keys and should almost never touch an array; `for...of` is the one you want for a sequence. If you catch yourself writing `for (const i in arr) { arr[i] }`, switch to `for (const x of arr)`.

```quiz
id: ci-forin-forof
question: "What does `for (const x in ['a', 'b'])` bind `x` to on each pass?"
options:
  - text: '`"0"` then `"1"` — the array''s index keys, as strings'
    correct: true
  - '`"a"` then `"b"` — the values'
  - "`0` then `1` — the indexes as numbers"
  - "It throws, because `for...in` needs an object"
explain: "`for...in` enumerates an object's keys; an array's keys are its indexes, yielded as strings `\"0\"`, `\"1\"`. To get the values `\"a\"`, `\"b\"`, use `for...of`. Mixing them up is a classic array bug."
```

```mistakes
- **Using `for...in` to loop array values.** It yields string index keys and any enumerable inherited properties, not the elements. Use `for...of` for values.
- **Spreading or `Array.from`-ing an infinite generator.** Both are eager — they pull to `done`. On an endless sequence they never return. Bound it first.
- **Destructuring more values than a generator yields.** `const [a, b, c] = twoValueGen()` leaves `c` as `undefined`; the generator simply ran out. Match the count, or use a rest element.
- **Reaching for `.map`/`.filter` on a raw iterable.** A generator or `Set` has no array methods. Collect it first — `[...it]` or `Array.from(it)` — then use array methods, or map inline with `Array.from(it, fn)`.
```

## Practice

```task
id: ci-first-rest
title: Split an iterable into head and rest
goal: |
  Work in `~/lab/iterators-and-generators`. Write `split.ts` with a generator `function* ids()` that yields `1, 2, 3, 4`. Destructure it into a `first` value and a `rest` array with `const [first, ...rest] = ids()`, then print `first` and `rest` on separate lines.

  The output must be exactly:

  ```
  1
  [ 2, 3, 4 ]
  ```
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'A generator is iterable, so array destructuring works on it directly.'
  - 'Use `const [first, ...rest] = ids()`.'
  - 'Print `first` and `rest` with two `console.log` calls.'
checks:
  - name: It splits head from the rest
    run: cd /home/learner/lab/iterators-and-generators && node split.ts
    expect: |
      1
      [ 2, 3, 4 ]
  - name: It destructures with a rest element
    run: cd /home/learner/lab/iterators-and-generators && grep -qE '\.\.\.rest' split.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/iterators-and-generators
  cat > split.ts <<'EOF'
  function* ids() {
    yield 1
    yield 2
    yield 3
    yield 4
  }

  const [first, ...rest] = ids()
  console.log(first)
  console.log(rest)
  EOF
  node split.ts
```

```task
id: ci-array-from-map
title: Dedupe and transform in one pass
goal: |
  Still in `~/lab/iterators-and-generators`, write `doubles.ts` that takes `[1, 2, 2, 3, 3, 3]`, removes duplicates with a `Set`, and uses `Array.from` with a map function to double each unique value — all in one `Array.from` call. Print the result.

  The output must be exactly:

  ```
  [ 2, 4, 6 ]
  ```
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Wrap the array in `new Set(...)` to dedupe.'
  - 'Pass the Set and a map function to `Array.from`: `Array.from(new Set(nums), (n) => n * 2)`.'
  - 'The map function runs as the array is built — no separate `.map` needed.'
checks:
  - name: It dedupes then doubles
    run: cd /home/learner/lab/iterators-and-generators && node doubles.ts
    expect: "[ 2, 4, 6 ]"
  - name: It uses Array.from with a map function
    run: cd /home/learner/lab/iterators-and-generators && grep -qE 'Array.from' doubles.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/iterators-and-generators
  cat > doubles.ts <<'EOF'
  const nums = [1, 2, 2, 3, 3, 3]
  const result = Array.from(new Set(nums), (n) => n * 2)
  console.log(result)
  EOF
  node doubles.ts
```
