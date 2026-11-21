---
id: consuming-iterables
title: "Consuming iterables"
summary: "You have built iterables, and this lesson drives them. Every JavaScript consumer that walks a sequence uses the same iterable protocol. That covers `for...of`, the spread `...`, array destructuring, `Array.from` and spreading into a function call, so all of them work on your generators and classes as they do on arrays. This lesson uses each one on a `Set` and a generator. It draws the line between `for...of`, which walks the values of an iterable, and `for...in`, which walks the keys of an object, and says when to use each."
minutes: 25
objectives:
  - "Walk any iterable with `for...of`"
  - "Spread an iterable into an array and into a function call"
  - "Pull values positionally with array destructuring, including a rest element"
  - "Collect an iterable with `Array.from`, with and without a map function"
  - "Tell `for...of`, which walks iterable values, from `for...in`, which walks object keys"
sources:
  - title: "MDN: for...of"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/for...of
  - title: "MDN: Spread Syntax"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Spread_syntax
resources:
  - title: "MDN: Destructuring"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Destructuring
    kind: docs
    note: "The reference for destructuring, including the `[a, b, ...rest]` array form in this lesson. Array destructuring drives an iterator, so it works on any iterable, not only arrays."
  - title: "MDN: Array.from()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/from
    kind: reference
    note: "The static method that creates a new, shallow-copied array from an iterable or array-like object. Its optional second argument is a map function that runs on each value as the array is built."
---

## One protocol, many consumers

The gain from the iterable protocol is that you learn the consumers once and they work on everything. `for...of`, spread, destructuring and `Array.from` all do the same thing behind the scenes. They call `[Symbol.iterator]()` and pull with `next()` until `done`, so a generator, a `Set`, a `Map`, a string and an array are all valid inputs. Here are three consumers on one `Set`:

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

`for...of` walked the values of the `Set` and printed `3`, `1` and `2`. The `Set` had already dropped the second `3`, and it keeps values in the order they were first added. The spread `[...unique]` collected the same values into a real array. Then `Math.max(...unique)` spread the `Set` straight into a function call, so `Math.max` received `3`, `1` and `2` as separate arguments and returned `3`. None of these needs an array. They ask only for the iterable protocol, which the `Set` has.

## Destructuring pulls positionally

Array destructuring is a consumer too. `const [a, b] = iterable` calls the iterator and takes the first values in order, and a rest element `...rest` collects everything left into an array. It works on any iterable, including a generator that can be used only once:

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

`const [first, second] = three()` drove the generator exactly twice, so `first` is `"a"`, `second` is `"b"` and the third value was never pulled. The first line prints `a b`. The `[head, ...rest]` form took `10` as `head` and gathered `20`, `30` and `40` into `rest`, so the second line prints `10` and then the array. Destructuring takes values from the front of a sequence by position, without a loop.

## `Array.from` collects and maps

Spread and `Array.from` both turn an iterable into an array. `Array.from` also takes an optional map function that it applies while it collects, so you can skip a separate `.map()`:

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

`Array.from(set)` gives the same result as `[...set]`. `Array.from(set, (n) => n * 10)` mapped each value while building the array, so it produced `[ 10, 20, 30 ]` in one pass. `Array.from("hi")` split a string into its characters, because a string is iterable. Use `Array.from` with a map function when you would otherwise spread and then call `.map`, and use spread when you want only the values.

```quiz
id: ci-spread-call
question: "`Math.max(...mySet)`, where `mySet` is a `Set<number>`. Why does this work?"
options:
  - text: "Spread drives the iterator of the `Set` and passes its values to `Math.max` as separate arguments"
    correct: true
  - "`Math.max` has special support for sets, because sets often hold numbers"
  - "A `Set` is an array underneath, because it stores its values in order"
  - "It does not work, because `Math.max` needs an array"
explain: "Spread in a function call works on any iterable, not only arrays. It pulls the values of the `Set` and passes them as separate arguments, and `Math.max` compares them as usual."
```

## `for...of` and `for...in`

The two loops look alike and do different things. `for...of` walks the values of an iterable. `for...in` walks the keys of an object, and for an array that means the indexes as strings, not the elements:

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

`for...in` printed `0`, `1` and `2`, the property keys of the array as strings. `for...of` printed `a`, `b` and `c`, the values. `for...in` lists the enumerable keys of an object, including inherited ones, and it is almost never the right loop for an array. `for...of` is the loop for a sequence. If you find yourself writing `for (const i in arr) { arr[i] }`, switch to `for (const x of arr)`.

```quiz
id: ci-forin-forof
question: "What does `for (const x in ['a', 'b'])` bind `x` to on each pass?"
options:
  - text: '`"0"` and then `"1"`, because `for...in` walks the index keys of the array as strings'
    correct: true
  - '`"a"` and then `"b"`, because `for...in` walks the values'
  - "`0` and then `1`, because array indexes are numbers"
  - "Nothing, because `for...in` throws on an array"
explain: "`for...in` lists the keys of an object, and the keys of an array are its indexes as the strings `\"0\"` and `\"1\"`. To get the values `\"a\"` and `\"b\"`, use `for...of`. Mixing the two up is a common bug with arrays."
```

```mistakes
- **Using `for...in` to loop over array values.** It gives the indexes as string keys, plus any enumerable inherited properties, not the elements. Use `for...of` for values.
- **Spreading an infinite generator or passing it to `Array.from`.** Both are eager and pull until `done`, so on an endless sequence they never return. Limit the sequence first.
- **Destructuring more values than a generator yields.** `const [a, b, c] = twoValueGen()` leaves `c` as `undefined`, because the generator ran out. Match the count, or use a rest element.
- **Expecting array methods on an iterable that is not an array.** A `Set` has no `.map`, so `set.map(f)` is error `TS2339`. A generator has `map` and `filter` iterator helpers, but they return another iterator, not an array, so `console.log(gen.map(f))` prints `Object [Iterator Helper] {}`. Collect the values with `[...it]`, `Array.from(it)` or `.toArray()`, or map while collecting with `Array.from(it, fn)`.
```

## Practice

```task
id: ci-first-rest
title: Split an iterable into head and rest
goal: |
  Work in `~/lab/iterators-and-generators`. Write `split.ts` with two parts:

  - A generator `function* ids()` that yields `1`, `2`, `3` and `4`.
  - The destructuring `const [first, ...rest] = ids()`, and two `console.log` calls that print `first` and then `rest`.

  The output of `node split.ts` must be exactly:

  ```
  1
  [ 2, 3, 4 ]
  ```

  A second check looks for `...rest` in `split.ts`.
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'A generator is iterable, so array destructuring works on it directly.'
  - 'Use `const [first, ...rest] = ids()`.'
  - 'Print `first` and `rest` with two `console.log` calls.'
checks:
  - name: It splits the first value from the rest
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
  Work in `~/lab/iterators-and-generators`. Write `doubles.ts` with two parts:

  - The array `const nums = [1, 2, 2, 3, 3, 3]`.
  - One `Array.from` call that takes `new Set(nums)` to remove the duplicates and a map function that doubles each unique value, and a `console.log` that prints the result.

  The output of `node doubles.ts` must be exactly:

  ```
  [ 2, 4, 6 ]
  ```

  A second check looks for `Array.from` in `doubles.ts`.
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Wrap the array in `new Set(...)` to remove the duplicates.'
  - 'Pass the set and a map function to `Array.from`, as in `Array.from(new Set(nums), (n) => n * 2)`.'
  - 'The map function runs as the array is built, so no separate `.map` is needed.'
checks:
  - name: It removes duplicates and then doubles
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
