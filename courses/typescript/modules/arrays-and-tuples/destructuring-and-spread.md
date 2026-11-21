---
id: destructuring-and-spread
title: Destructuring and spread
summary: "Two pieces of syntax built on `...` and `[ ]` make arrays easier to work with. Destructuring pulls elements out by position into named variables, with holes to skip, a rest element to gather the tail and defaults for missing slots. Spread expands an array back out, to copy it, merge two together or pass its elements as separate arguments. This lesson uses both, and shows that a spread copy is shallow."
minutes: 25
objectives:
  - "Pull elements out by position with array destructuring"
  - "Skip elements with holes and gather the tail with a rest element"
  - "Supply a default for a missing element"
  - "Copy and merge arrays with the spread `...`"
  - "Pass array elements as separate arguments with spread, and know the copy is shallow"
sources:
  - title: "MDN: Destructuring assignment"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Destructuring_assignment
  - title: "MDN: Spread syntax (...)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Spread_syntax
  - title: "MDN: Rest parameters"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Functions/rest_parameters
resources:
  - title: "TypeScript Handbook: Destructuring"
    url: https://www.typescriptlang.org/docs/handbook/variable-declarations.html#destructuring
    kind: docs
    note: "How TypeScript types a destructuring pattern, including the rest element and defaults, and the reference for the types behind the runtime behaviour in this lesson."
  - title: "MDN: Array.prototype.concat"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/concat
    kind: reference
    note: "The method that spread replaces for merging arrays. It is worth knowing both, since `concat` reads clearly when you are joining a known list of arrays."
---

## Destructuring pulls elements out by position

Destructuring assigns array elements to variables by their position, in one statement. The pattern on the left mirrors the array on the right:

```console runnable
$ mkdir -p ~/lab/arrays-and-tuples/destructure

$ cd ~/lab/arrays-and-tuples/destructure

$ cat > basic.ts <<'EOF'
const [first, second] = [10, 20]
console.log(first, second)
EOF

$ node basic.ts
10 20
```

`first` takes the element at position `0`, and `second` the one at position `1`. You choose the names, and the positions do the matching. To skip elements you do not want, leave a hole, which is a comma with nothing before it:

```console runnable
$ cat > skip.ts <<'EOF'
const [, second, , fourth] = [1, 2, 3, 4]
console.log(second, fourth)
EOF

$ node skip.ts
2 4
```

The two empty slots skip positions `0` and `2`, so `second` is `2` and `fourth` is `4`.

## A rest element gathers the tail

A `...name` at the end of the pattern collects everything left over into a new array. The first elements go to the named variables, and everything else lands in the rest array:

```console runnable
$ cat > rest.ts <<'EOF'
const [head, ...tail] = [1, 2, 3, 4]
console.log(head)
console.log(tail)
EOF

$ node rest.ts
1
[ 2, 3, 4 ]
```

`head` is `1`, and `tail` is a new array, `[2, 3, 4]`. The rest element is typed as an array of the element type, so for a `number[]` source, `tail` is `number[]`:

```console runnable
$ cat > resttype.ts <<'EOF'
const nums: number[] = [1, 2, 3, 4]
const [head, ...tail] = nums
EOF

$ tsc --declaration --emitDeclarationOnly resttype.ts

$ cat resttype.d.ts
declare const nums: number[];
declare const head: number, tail: number[];
```

The declaration lists both names in one statement: `head` is `number` and `tail` is `number[]`. The rest element must come last, since it takes everything that remains.

## Defaults fill a missing slot

If a position has no element, because the array is shorter than the pattern, the variable is `undefined`. Give it a default with `=` to supply a value instead:

```console runnable
$ cat > default.ts <<'EOF'
const [a = 100, b = 200] = [1]
console.log(a, b)
EOF

$ node default.ts
1 200
```

`a` got the real element `1`. `b` had no element, so its default `200` applied. A default fires only when the slot is `undefined`. That is close to the `??` rule from [[variables-and-operators]], with one difference: `??` also replaces `null`, and a default does not.

```quiz
id: ds-rest-position
question: "Where must a rest element `...rest` appear in a destructuring pattern?"
options:
  - text: "Last, because it gathers every remaining element, so nothing can follow it"
    correct: true
  - "First, because the named variables pick from what the rest leaves behind"
  - "Anywhere in the pattern, because the compiler matches the named variables around it"
  - "Alone, because a rest element cannot share a pattern with named variables"
explain: "A rest element collects whatever is left, so it has to be last. JavaScript rejects a pattern with anything after the rest, and tsc reports it as `TS2462`."
```

## Spread expands an array back out

The same `...` that gathers in a pattern does the opposite in an expression. There it *spreads* an array's elements out. Use it to merge arrays and to copy one:

```console runnable
$ cat > spread.ts <<'EOF'
const low = [1, 2]
const high = [3, 4]
const all = [...low, ...high]
console.log(all)
const copy = [...all]
copy.push(5)
console.log(all)
console.log(copy)
EOF

$ node spread.ts
[ 1, 2, 3, 4 ]
[ 1, 2, 3, 4 ]
[ 1, 2, 3, 4, 5 ]
```

`[...low, ...high]` lays both arrays' elements into a new one, `[1, 2, 3, 4]`. `[...all]` makes a copy, and pushing `5` onto the copy leaves `all` unchanged, which shows they are separate arrays. This is the usual way to copy an array, or to add to one without mutating the original.

Spread also turns an array into separate arguments for a function that expects them, like `Math.max`, which takes numbers rather than an array:

```console runnable
$ cat > args.ts <<'EOF'
const nums = [3, 7, 2, 9, 4]
console.log(Math.max(...nums))
EOF

$ node args.ts
9
```

## A spread copy is shallow

A spread copy is *shallow*. It makes a new outer array, but the elements inside are the same references. If the elements are objects or nested arrays, both copies point at the same inner values:

```console runnable
$ cat > shallow.ts <<'EOF'
const nested = [[1], [2]]
const copy = [...nested]
copy[0].push(99)
console.log(nested[0])
EOF

$ node shallow.ts
[ 1, 99 ]
```

Pushing into `copy[0]` also changed `nested[0]`, because both arrays hold the same inner `[1]`. Spread copies one level deep. For a fully independent copy of nested data, use `structuredClone`, which [[the-standard-library]] covers.

```mistakes
- **Putting a rest element anywhere but last.** `[...rest, last]` is a syntax error, and tsc reports it as `TS2462`. The rest gathers the tail, so it comes at the end.
- **Expecting a spread copy to be deep.** `[...arr]` copies one level. Nested objects and arrays are shared. Use `structuredClone` for a deep copy.
- **Confusing gather and spread.** `...` in a pattern, on the left of `=`, gathers. `...` in an expression spreads. It is the same symbol working in opposite directions.
- **Forgetting a default only fires on `undefined`.** `[a = 5] = [0]` gives `a === 0`, not `5`, because `0` is present and the default does not apply. A `null` element does not trigger it either.
```

## Practice

```task
id: ds-head-tail
title: Split head from tail
goal: |
  Work in `~/lab/arrays-and-tuples/destructure`. Write `split.ts` with a `const queue = [10, 20, 30, 40]`. Destructure the first element into `next` and the rest into `waiting`, then print `next` on one line and the `waiting` array on the next.

  The output must be exactly:

  ```
  10
  [ 20, 30, 40 ]
  ```
setup: |
  mkdir -p /home/learner/lab/arrays-and-tuples/destructure
hints:
  - 'The pattern is `const [next, ...waiting] = queue`.'
  - 'The rest element must come last.'
  - 'Print `next`, then `waiting`.'
checks:
  - name: The head and the tail print in order
    run: cd /home/learner/lab/arrays-and-tuples/destructure && node split.ts
    expect: |
      10
      [ 20, 30, 40 ]
solution: |
  cd ~/lab/arrays-and-tuples/destructure
  cat > split.ts <<'EOF'
  const queue = [10, 20, 30, 40]
  const [next, ...waiting] = queue
  console.log(next)
  console.log(waiting)
  EOF
  node split.ts
```

```task
id: ds-merge-copy
title: Merge two arrays without mutating
goal: |
  Still in `~/lab/arrays-and-tuples/destructure`, write `merge.ts` with `const a = [1, 2]` and `const b = [3, 4]`. Build `const both` by spreading `a` then `b`. Push `5` onto `both`, then print `both` and then `a`, proving `a` was not touched.

  The output must be exactly:

  ```
  [ 1, 2, 3, 4, 5 ]
  [ 1, 2 ]
  ```
setup: |
  mkdir -p /home/learner/lab/arrays-and-tuples/destructure
hints:
  - '`const both = [...a, ...b]` makes a new array.'
  - 'Pushing onto `both` does not change `a`, because spread copied the elements out.'
  - 'Print `both`, then `a`.'
checks:
  - name: The merged-and-pushed array and the untouched source print in order
    run: cd /home/learner/lab/arrays-and-tuples/destructure && node merge.ts
    expect: |
      [ 1, 2, 3, 4, 5 ]
      [ 1, 2 ]
solution: |
  cd ~/lab/arrays-and-tuples/destructure
  cat > merge.ts <<'EOF'
  const a = [1, 2]
  const b = [3, 4]
  const both = [...a, ...b]
  both.push(5)
  console.log(both)
  console.log(a)
  EOF
  node merge.ts
```
