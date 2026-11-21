---
id: readonly-arrays-and-tuples
title: readonly arrays and tuples
summary: "A `readonly number[]` is an array you can read but not change. The mutating methods like `push` are gone from its type, index assignment is rejected, and the same holds for a `readonly` tuple. This lesson makes arrays and tuples immutable, shows which operations disappear and the errors they raise, and covers the one-way assignability rule: a mutable array fits where a readonly one is wanted, but never the reverse."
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
    note: "`as const` makes an array or tuple literal `readonly` at every level in one step, the quickest way to get the immutability this lesson declares by hand."
  - title: "MDN: Object.freeze"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/freeze
    kind: docs
    note: "The runtime counterpart. `readonly` is checked only at compile time, and `Object.freeze` is how you enforce immutability while the code runs."
---

## readonly removes the mutating methods

Put `readonly` in front of an array type and you get an array you can read but not change. The compiler enforces this by removing the mutating methods, such as `push`, `pop`, `splice` and `sort`, from the type entirely:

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

The error is `TS2339: Property 'push' does not exist`. It does not say that pushing is forbidden. It says the method is missing, because `push` is not part of the `readonly number[]` type. The methods that only read, such as `map`, `filter`, `slice` and `concat`, all remain, and so do indexing and `length`, because none of them change the array:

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

There is a second spelling, `ReadonlyArray<number>`, which means the same as `readonly number[]`. The two relate the way `Array<T>` and `T[]` do in the first lesson. Use whichever reads better.

## Index assignment is rejected too

Removing `push` would mean little if you could still overwrite an element by index, so `readonly` blocks that as well:

```console runnable
$ cat > idx.ts <<'EOF'
const nums: readonly number[] = [1, 2, 3]
nums[0] = 9
EOF

$ tsc --noEmit idx.ts
idx.ts(2,1): error TS2542: Index signature in type 'readonly number[]' only permits reading.
```

`TS2542` says the index signature only permits reading. With the methods gone and the index read-only, no typed code can change the array's contents.

```quiz
id: ro-what-goes
question: "On a `readonly number[]`, which operation still type-checks?"
options:
  - text: "`nums.map(n => n + 1)`, because `map` does not mutate, so it stays on the type"
    correct: true
  - "`nums.push(4)`, because adding to the end leaves the existing elements alone"
  - "`nums[0] = 9`, because the read-only rule protects the length, not the values"
  - "`nums.sort()`, because sorting keeps the same elements"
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

`TS2540` says the element at position `0` is a read-only property. A `readonly` tuple locks both the length and the contents, which closes the gap where a plain tuple still allowed `push`. The `as const` assertion from [[variables-and-operators]] produces these readonly types in one step, and it makes every nested array and object in the literal readonly too.

## The one-way rule

Immutability creates a direction. A mutable array can be used wherever a `readonly` one is wanted. Promising not to change something you were allowed to change is always safe:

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

`TS4104` spells it out. In practice, type a function parameter as `readonly T[]` whenever the function only reads the array. It costs the caller nothing, since any array fits, and it documents and enforces that the function will not change what it was given.

```quiz
id: ro-direction
question: "Which assignment is allowed?"
options:
  - text: "A `number[]` assigned to a `readonly number[]` variable, because giving up the right to mutate is safe"
    correct: true
  - "A `readonly number[]` assigned to a `number[]` variable, because the elements have the same type"
  - "Neither direction, because the two array types are unrelated"
  - "Both directions, because the read-only marker is erased at runtime"
explain: "A mutable array fits where a readonly one is expected, because giving up the right to mutate is safe. The reverse would let code mutate an array that was promised immutable, so the compiler rejects it with `TS4104`."
```

```mistakes
- **Thinking `readonly` freezes the array at runtime.** It is a compile-time check only, and the emitted JavaScript can still mutate the array. Use `Object.freeze` for a runtime guarantee.
- **Expecting `const` to do what `readonly` does.** `const` stops reassigning the variable, and `readonly` stops changing the contents. They are independent, and you often want both.
- **Returning a `readonly` array and assigning it to a mutable variable.** That is the forbidden direction, `TS4104`. Keep it `readonly`, or copy it with `[...arr]` to get a fresh mutable array.
- **Not using `readonly` on read-only parameters.** A function that only reads its array argument should type it `readonly T[]`, which accepts every array and promises not to mutate it.
- **Expecting `readonly` to reach inside the elements.** It is shallow. A `readonly { x: number }[]` blocks `push` and index assignment, but `pts[0].x = 5` still compiles. Mark the element's properties `readonly` as well, as [[objects-and-interfaces]] shows, or use `as const` on a literal.
```

## Practice

```task
id: ro-reject-mutation
title: Make an array readonly and prove it
goal: |
  Work in `~/lab/arrays-and-tuples/immutable`. Write `frozen.ts` with a `const days` typed `readonly string[]` holding `"mon"`, `"tue"`, `"wed"`, then on the next line call `days.push("thu")`. Run `tsc --noEmit frozen.ts`, capture the output into `err.txt`, and confirm it reported `TS2339`, because `push` does not exist on the readonly type.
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
  Still in `~/lab/arrays-and-tuples/immutable`, write `sum.ts` with a function `total(nums: readonly number[])` that returns the sum with `reduce`, proving a `readonly` array still supports the non-mutating methods. Call it with a plain `number[]` of `[10, 20, 30]` and print the result.

  The output must be exactly:

  ```
  60
  ```
setup: |
  mkdir -p /home/learner/lab/arrays-and-tuples/immutable
hints:
  - 'The parameter type is `readonly number[]`.'
  - '`reduce` does not mutate, so it is available on a readonly array.'
  - 'A plain `number[]` argument is accepted: mutable fits readonly.'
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
