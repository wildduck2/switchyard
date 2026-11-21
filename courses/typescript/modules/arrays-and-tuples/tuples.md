---
id: tuples
title: Tuples
summary: "A tuple is an array with a fixed length and a type for each position. `[string, number]` is a pair whose first element is always a string and whose second is always a number. This lesson declares tuples, reads each element at its own type, watches the compiler reject the wrong length or the wrong order, and covers the two places tuples are most useful: returning several typed values from a function, and labeling positions so their meaning is clear."
minutes: 25
objectives:
  - "Declare a tuple with a type per position, like `[string, number]`"
  - "Read each element at its own position type"
  - "See the compiler reject a wrong length, order or out-of-range index"
  - "Label tuple positions for readability"
  - "Return several typed values from a function with a tuple"
sources:
  - title: "TypeScript Handbook: Tuple types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#tuple-types
  - title: "TypeScript 4.0: Labeled tuple elements"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-0.html#labeled-tuple-elements
  - title: "TypeScript 3.0: Optional elements in tuple types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-0.html#optional-elements-in-tuple-types
resources:
  - title: "TypeScript Handbook: Object types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
    kind: docs
    note: "The chapter that covers tuple types next to object and array types, and the reference for the full tuple syntax, including optional, rest and readonly elements."
  - title: "MDN: Destructuring assignment"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Destructuring_assignment
    kind: docs
    note: "How to pull a tuple's positions into named variables at runtime, which is how most code reads a tuple."
---

## A type for each position

An array has one element type for every slot. A *tuple* is different. It has a fixed number of elements, and each position has its own type. `[string, number]` is a pair, first a string and then a number, and the compiler knows which is which:

```console runnable
$ mkdir -p ~/lab/arrays-and-tuples/tuples

$ cd ~/lab/arrays-and-tuples/tuples

$ cat > pair.ts <<'EOF'
const entry: [string, number] = ["age", 30]
console.log(entry[0])
console.log(entry[1])
EOF

$ node pair.ts
age
30
```

`entry[0]` is typed `string` and `entry[1]` is typed `number`. The types come from the position, not from one shared element type. Compare `(string | number)[]`, an array that can hold any number of elements, each a string or a number, at any index. This tuple holds exactly two elements in a known order.

## The length and the order are enforced

Because the shape is fixed, the compiler holds you to it. Give a tuple the wrong number of elements and it complains:

```console runnable
$ cat > short.ts <<'EOF'
const entry: [string, number] = ["age"]
EOF

$ tsc --noEmit short.ts
short.ts(1,7): error TS2322: Type '[string]' is not assignable to type '[string, number]'.
  Source has 1 element(s) but target requires 2.
```

The message is precise: the source has one element, the target requires two. Put the right number in the wrong order and each mismatched position is its own error:

```console runnable
$ cat > order.ts <<'EOF'
const entry: [string, number] = [30, "age"]
EOF

$ tsc --noEmit order.ts
order.ts(1,34): error TS2322: Type 'number' is not assignable to type 'string'.
order.ts(1,38): error TS2322: Type 'string' is not assignable to type 'number'.
```

Reaching past the end is caught too. A two-element tuple has no element at index `2`:

```console runnable
$ cat > past.ts <<'EOF'
const entry: [string, number] = ["age", 30]
console.log(entry[2])
EOF

$ tsc --noEmit past.ts
past.ts(2,19): error TS2493: Tuple type '[string, number]' of length '2' has no element at index '2'.
```

`TS2493` is a tuple-only error. A plain array would have let `entry[2]` through as the element type. Catching it is what the fixed length buys you.

```quiz
id: tup-vs-array
question: "How does `[string, number]` differ from `(string | number)[]`?"
options:
  - text: "The tuple holds exactly two elements, a string then a number, while the array holds any number, each a string or a number"
    correct: true
  - "They are the same type, because both allow strings and numbers"
  - "The tuple can grow while the array cannot, because a tuple type lists only the minimum elements"
  - "The tuple allows only numbers, because its last position decides the element type"
explain: "A tuple fixes the length and the type at each position. `(string | number)[]` is an ordinary array of any length whose elements are each a string or a number, in any order."
```

## Destructuring a tuple

Real code rarely reads a tuple by numeric index. It destructures the tuple into named variables by position, which reads much better:

```console runnable
$ cat > destr.ts <<'EOF'
const entry: [string, number] = ["age", 30]
const [key, value] = entry
console.log(key)
console.log(value + 1)
EOF

$ node destr.ts
age
31
```

`key` picks up the `string` and `value` the `number`, each with the right type, so `value + 1` is valid arithmetic and prints `31`. Destructuring has its own lesson later in this module. Here it shows why a tuple's fixed order matters.

## Labels and the function-return use

A bare `[string, number]` does not say what the two values mean. Since TypeScript 4.0 you can label the positions. The labels are documentation only and change nothing at runtime, but they make the type readable:

```console runnable
$ cat > rgb.ts <<'EOF'
const rgb: [red: number, green: number, blue: number] = [255, 128, 0]
EOF

$ tsc --declaration --emitDeclarationOnly rgb.ts

$ cat rgb.d.ts
declare const rgb: [red: number, green: number, blue: number];
```

The most common use of a tuple is returning several typed values from a function without inventing an object for them. React's `useState` works this way, returning a value and its setter as a pair. This function returns a pair too:

```console runnable
$ cat > swap.ts <<'EOF'
function swap(pair: [string, number]): [number, string] {
  return [pair[1], pair[0]]
}
console.log(swap(["id", 7]))
EOF

$ node swap.ts
[ 7, 'id' ]
```

`swap` takes a `[string, number]` and returns a `[number, string]`, so the type records that the positions flipped. The caller can destructure the result and get both values, each correctly typed.

```quiz
id: tup-labels
question: "What do labels add to a tuple type, as in `[x: number, y: number]`?"
options:
  - text: "Readability only, because they document each position and change nothing at runtime"
    correct: true
  - "They make the elements optional, because a labeled position can be left out"
  - "They enforce the values at runtime, because the labels are emitted as checks"
  - "They turn the tuple into an object, because each label becomes a property name"
explain: "Labeled tuple elements are a documentation feature. They name each position in the type for clarity but produce no runtime code and impose no new checks."
```

```mistakes
- **Using a tuple where an object is clearer.** Two or three positional values are fine. Past that, name them with an object, because `[string, number, boolean, number]` is a puzzle at the call site.
- **Expecting a tuple to stop `push`.** The compiler still lets you call `push` on a tuple, and the array grows past the length its type claims. Make it `readonly`, as the next lesson shows, to lock the length down.
- **Confusing `[string, number]` with `(string | number)[]`.** The first is a fixed pair and the second is an array of any length. They are not interchangeable.
- **Reading a tuple by index everywhere.** Destructure it into named variables (`const [key, value] = entry`), so the code says what each position means.
```

## Practice

```task
id: tup-return
title: Return a labeled pair from a function
goal: |
  Work in `~/lab/arrays-and-tuples/tuples`. Write `minmax.ts` with a function `minMax(nums: number[])` whose return type is the labeled tuple `[min: number, max: number]`, returning the smallest and largest with `Math.min(...nums)` and `Math.max(...nums)`. Call it with `[4, 9, 1, 7]`, destructure the result into `low` and `high`, and print each on its own line.

  The output must be exactly:

  ```
  1
  9
  ```
setup: |
  mkdir -p /home/learner/lab/arrays-and-tuples/tuples
hints:
  - 'The return annotation is `[min: number, max: number]`.'
  - '`Math.min(...nums)` and `Math.max(...nums)` spread the array in.'
  - 'Destructure the call: `const [low, high] = minMax([4, 9, 1, 7])`.'
checks:
  - name: The min and the max print in order
    run: cd /home/learner/lab/arrays-and-tuples/tuples && node minmax.ts
    expect: |
      1
      9
  - name: The return type is an annotated tuple
    run: cd /home/learner/lab/arrays-and-tuples/tuples && grep -Eq 'min.*number.*max.*number' minmax.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/arrays-and-tuples/tuples
  cat > minmax.ts <<'EOF'
  function minMax(nums: number[]): [min: number, max: number] {
    return [Math.min(...nums), Math.max(...nums)]
  }
  const [low, high] = minMax([4, 9, 1, 7])
  console.log(low)
  console.log(high)
  EOF
  node minmax.ts
```

```task
id: tup-length-caught
title: Let the compiler catch a wrong-length tuple
goal: |
  Still in `~/lab/arrays-and-tuples/tuples`, write `coord.ts` that declares `const point: [number, number]` but assigns it a three-element array `[1, 2, 3]`. Run `tsc --noEmit coord.ts`, capture the output into `err.txt`, and confirm it reported `TS2322`, which shows the compiler enforcing the tuple length.
setup: |
  mkdir -p /home/learner/lab/arrays-and-tuples/tuples
hints:
  - 'Declare `const point: [number, number] = [1, 2, 3]`.'
  - 'Capture both streams: `tsc --noEmit coord.ts > err.txt 2>&1`.'
  - 'Add `|| true` since tsc exits non-zero on the error.'
checks:
  - name: The wrong tuple length was caught
    run: cd /home/learner/lab/arrays-and-tuples/tuples && grep -q 'TS2322' err.txt && echo ok
    expect: ok
solution: |
  cd ~/lab/arrays-and-tuples/tuples
  cat > coord.ts <<'EOF'
  const point: [number, number] = [1, 2, 3]
  EOF
  tsc --noEmit coord.ts > err.txt 2>&1 || true
  cat err.txt
```
