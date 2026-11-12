---
id: readonly-arrays-and-tuples
title: readonly arrays and tuples
summary: "A `readonly number[]` is an array you can read but not change: the mutating methods like `push` are gone from its type, index assignment is rejected, and the same holds for a `readonly` tuple. This lesson makes arrays and tuples immutable, sees exactly which operations disappear and the errors they raise, and covers the one-way assignability rule — a mutable array fits where a readonly one is wanted, but never the reverse."
minutes: 20
objectives:
  - "Make an array immutable with `readonly T[]` or `ReadonlyArray<T>`"
  - "See the mutating methods vanish from the type"
  - "Make a tuple immutable with a `readonly` prefix"
  - "Read the errors for a forbidden mutation"
  - "Apply the one-way rule: mutable fits readonly, not the reverse"
sources:
  - title: "TypeScript Handbook: The readonly Array"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#the-readonlyarray-type
  - title: "TypeScript Handbook: readonly tuple types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#readonly-tuple-types
  - title: "MDN: Array.prototype.push"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/push
resources:
  - title: "TypeScript Handbook: const assertions"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-4.html#const-assertions
    kind: reference
    note: "`as const` makes an array or tuple literal deeply `readonly` in one step — the quickest route to the immutability this lesson declares by hand."
  - title: "MDN: Object.freeze"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/freeze
    kind: docs
    note: "The runtime counterpart — `readonly` is a compile-time guarantee only; `Object.freeze` is how you enforce immutability when the code actually runs."
---

## readonly removes the mutating methods

Put `readonly` in front of an array type and you get an array you can read but not change. The compiler enforces this by **removing the mutating methods** — `push`, `pop`, `splice`, `sort` and the rest — from the type entirely:

```console runnable
$ mkdir -p ~/lab/arrays-and-tuples/immutable

$ cd ~/lab/arrays-and-tuples/immutable

$ cat > push.ts <<'EOF'
const nums: readonly number[] = [1, 2, 3]
nums.push(4)
EOF

$ tsc --noEmit push.ts
push.ts(2,6): error TS2339: Property 'push' does not exist on type 'readonly number[]'.
```

The error is `TS2339: Property 'push' does not exist` — not "push is forbidden," but "push is not there." On a `readonly number[]`, `push` genuinely is not part of the type. The read-only methods — `map`, `filter`, `slice`, `concat`, indexing, `length` — all remain, because none of them change the array:

```console runnable
$ cat > read.ts <<'EOF'
const nums: readonly number[] = [1, 2, 3]
console.log(nums.length)
console.log(nums.map(n => n * 2))
EOF

$ node read.ts
3
[ 2, 4, 6 ]
```

There is a second spelling, `ReadonlyArray<number>`, which means exactly the same as `readonly number[]` — the same relationship as `Array<T>` and `T[]` from the first lesson. Use whichever reads better.

## Index assignment is rejected too

Removing `push` would be hollow if you could still overwrite an element by index, so `readonly` blocks that as well:

```console runnable
$ cat > idx.ts <<'EOF'
const nums: readonly number[] = [1, 2, 3]
nums[0] = 9
EOF

$ tsc --noEmit idx.ts
idx.ts(2,1): error TS2542: Index signature in type 'readonly number[]' only permits reading.
```

`TS2542` says the index signature only permits reading. Between the missing methods and the read-only index, there is no typed way to change the array's contents — which is the whole point.

```quiz
id: ro-what-goes
question: "On a `readonly number[]`, which operation still type-checks?"
options:
  - text: "`nums.map(n => n + 1)` — `map` does not mutate, so it stays"
    correct: true
  - "`nums.push(4)`"
  - "`nums[0] = 9`"
  - "`nums.sort()`"
explain: "`readonly` removes the mutating methods (`push`, `sort`, `splice`) and blocks index assignment. Non-mutating methods like `map`, `filter` and `slice` remain, because they return a new array and leave the original alone."
```

## readonly tuples

A tuple takes `readonly` the same way, and then its positions cannot be reassigned:

```console runnable
$ cat > tuple.ts <<'EOF'
const point: readonly [number, number] = [1, 2]
point[0] = 9
EOF

$ tsc --noEmit tuple.ts
tuple.ts(2,7): error TS2540: Cannot assign to '0' because it is a read-only property.
```

`TS2540` — the element at position `0` is a read-only property. A `readonly` tuple is the way to lock down both the length *and* the contents, closing the gap where a plain tuple still allowed `push`. (The `as const` assertion from the operators module produces exactly these deeply-readonly tuple and array types in one step.)

## The one-way rule

Immutability creates a direction. A mutable array can be used wherever a `readonly` one is wanted — promising not to change something you were allowed to change is always safe:

```console runnable
$ cat > widen.ts <<'EOF'
const mut: number[] = [1, 2, 3]
const ro: readonly number[] = mut
console.log(ro.length)
EOF

$ node widen.ts
3
```

The reverse is not allowed. A `readonly` array cannot be assigned to a mutable one, because that would hand code the power to `push` to something that promised to be immutable:

```console runnable
$ cat > narrow.ts <<'EOF'
const ro: readonly number[] = [1, 2, 3]
const mut: number[] = ro
EOF

$ tsc --noEmit narrow.ts
narrow.ts(2,7): error TS4104: The type 'readonly number[]' is 'readonly' and cannot be assigned to the mutable type 'number[]'.
```

`TS4104` spells it out. The practical lesson: type a function parameter as `readonly T[]` whenever the function only reads the array. It costs the caller nothing — any array fits — and it documents and enforces that the function will not mutate what it was handed.

```quiz
id: ro-direction
question: "Which assignment is allowed?"
options:
  - text: "A `number[]` assigned to a `readonly number[]` variable"
    correct: true
  - "A `readonly number[]` assigned to a `number[]` variable"
  - "Neither direction is allowed"
  - "Both directions are allowed"
explain: "A mutable array fits where a readonly one is expected — giving up the right to mutate is safe. The reverse would let code mutate an array that was promised immutable, so the compiler rejects it (TS4104)."
```

```mistakes
- **Thinking `readonly` freezes the array at runtime.** It is a compile-time check only; the emitted JavaScript can still mutate the array. Use `Object.freeze` for a runtime guarantee.
- **Expecting `const` to do what `readonly` does.** `const` stops reassigning the variable; `readonly` stops changing the contents. They are independent — you often want both.
- **Returning a `readonly` array and assigning it to a mutable variable.** That is the forbidden direction (TS4104). Keep it `readonly`, or copy it with `[...arr]` to get a fresh mutable array.
- **Not using `readonly` on read-only parameters.** A function that only reads its array argument should type it `readonly T[]` — it accepts every array and promises not to mutate.
```

## Practice

```task
id: ro-reject-mutation
title: Freeze an array and prove it
goal: |
  Work in `~/lab/arrays-and-tuples/immutable`. Write `frozen.ts` with a `const days` typed `readonly string[]` holding `"mon"`, `"tue"`, `"wed"`, then on the next line call `days.push("thu")`. Run `tsc --noEmit frozen.ts`, capture the output into `err.txt`, and confirm it reported `TS2339` — `push` not existing on the readonly type.
setup: |
  mkdir -p /home/learner/lab/arrays-and-tuples/immutable
hints:
  - 'Declare `const days: readonly string[] = ["mon", "tue", "wed"]`.'
  - 'Capture both streams: `tsc --noEmit frozen.ts > err.txt 2>&1`.'
  - 'Add `|| true` since tsc exits non-zero on the error.'
checks:
  - name: The mutation was rejected
    run: cd /home/learner/lab/arrays-and-tuples/immutable && grep -q 'TS2339' err.txt && echo ok
    expect: ok
solution: |
  cd ~/lab/arrays-and-tuples/immutable
  cat > frozen.ts <<'EOF'
  const days: readonly string[] = ["mon", "tue", "wed"]
  days.push("thu")
  EOF
  tsc --noEmit frozen.ts > err.txt 2>&1 || true
  cat err.txt
```

```task
id: ro-read-only-param
title: A read-only parameter still reads
goal: |
  Still in `~/lab/arrays-and-tuples/immutable`, write `sum.ts` with a function `total(nums: readonly number[])` that returns the sum with `reduce` — proving a `readonly` array still supports the non-mutating methods. Call it with a plain `number[]` of `[10, 20, 30]` and print the result.

  The output must be exactly:

  ```
  60
  ```
setup: |
  mkdir -p /home/learner/lab/arrays-and-tuples/immutable
hints:
  - 'The parameter type is `readonly number[]`.'
  - '`reduce` does not mutate, so it is available on a readonly array.'
  - 'A plain `number[]` argument is accepted — mutable fits readonly.'
checks:
  - name: The readonly parameter sums its argument
    run: cd /home/learner/lab/arrays-and-tuples/immutable && node sum.ts
    expect: '60'
  - name: The parameter is typed readonly
    run: cd /home/learner/lab/arrays-and-tuples/immutable && grep -q 'readonly' sum.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/arrays-and-tuples/immutable
  cat > sum.ts <<'EOF'
  function total(nums: readonly number[]): number {
    return nums.reduce((acc, n) => acc + n, 0)
  }
  const data: number[] = [10, 20, 30]
  console.log(total(data))
  EOF
  node sum.ts
```
