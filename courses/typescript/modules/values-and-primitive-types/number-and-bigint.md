---
id: number-and-bigint
title: Number and bigint
summary: "TypeScript has one type for ordinary numbers, `number`, and each one is a 64-bit floating-point value. That has two consequences. Very large whole numbers lose precision, and some decimals cannot be stored exactly. For whole numbers past the safe limit there is `bigint`. This lesson shows where `number` breaks down, when to use `bigint`, and why the two types cannot be added together."
minutes: 25
objectives:
  - Use `number` for every ordinary numeric value, whole or fractional
  - Name the safe-integer limit and see precision lost past it
  - See why some decimals are not exact
  - Reach for `bigint` when you need exact whole numbers past the limit
  - Explain why `number` and `bigint` cannot be mixed in arithmetic
sources:
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
  - title: "MDN: Number.MAX_SAFE_INTEGER"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Number/MAX_SAFE_INTEGER
  - title: "MDN: BigInt"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/BigInt
resources:
  - title: "MDN: Number"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Number
    kind: docs
    note: "The one numeric type and everything that comes with it: Infinity, NaN, the safe-integer helpers, and the floating-point behaviour behind the surprises in this lesson."
  - title: "MDN: Number.isSafeInteger"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Number/isSafeInteger
    kind: reference
    note: "It tells you whether a value is still in the exact-integer range. When a count might pass that range, switch to bigint."
---

## One type for all numbers

Many languages separate integers from floating-point numbers. JavaScript, and so TypeScript, does not. It has a single `number` type for whole numbers and fractions alike, so `42`, `3.14`, `-7`, `1e9` and `0xff` are all `number`.

```console runnable
$ mkdir -p ~/lab/values-and-primitive-types/numbers

$ cd ~/lab/values-and-primitive-types/numbers

$ cat > kinds.ts <<'EOF'
const whole = 42
const fraction = 3.14
const negative = -7
const big = 1e9
const hex = 0xff
console.log(whole, fraction, negative, big, hex)
EOF

$ node kinds.ts
42 3.14 -7 1000000000 255
```

Every `number` is stored as a 64-bit IEEE 754 floating-point value, the format C calls a `double`. That fact explains both surprises in this lesson.

## Where number loses precision

A 64-bit float can represent every whole number exactly only up to a limit, `Number.MAX_SAFE_INTEGER`, which is `9007199254740991` (2 to the 53rd, minus one). Past it there are not enough bits to keep every integer distinct, and arithmetic rounds without warning:

```console runnable
$ cat > limit.ts <<'EOF'
console.log(Number.MAX_SAFE_INTEGER)
console.log(9007199254740991 + 1)
console.log(9007199254740991 + 2)
console.log(9007199254740991 + 1 === 9007199254740991 + 2)
EOF

$ node limit.ts
9007199254740991
9007199254740992
9007199254740992
true
```

Look at the last three lines. Adding `1` and adding `2` to the limit give the same answer, `9007199254740992`, so the comparison prints `true` for two different sums. The precision to tell them apart is gone. This is how floating point works, not a TypeScript problem, and it affects any program that stores a large id, a database key or a nanosecond timestamp as a `number`.

Decimals have their own version of this. A float stores numbers in binary, so even a value like `0.1` has no exact representation, and sums come out slightly off:

```console runnable
$ node -e 'console.log(0.1 + 0.2)'
0.30000000000000004
```

`0.1 + 0.2` is not `0.3`. For money, and anything else that must be exact, work in whole units (cents, not dollars) or use a decimal library instead of raw floats.

```quiz
id: num-safe-integer
question: "Why does `9007199254740991 + 1 === 9007199254740991 + 2` evaluate to `true`?"
options:
  - The `===` operator only compares the first 15 digits of a number
  - text: "Both sums are past `Number.MAX_SAFE_INTEGER`, so they round to the same float"
    correct: true
  - TypeScript rounds large number literals when it compiles the file
  - Adding to a value that large always returns the value unchanged
explain: "`number` is a 64-bit float. Above `Number.MAX_SAFE_INTEGER` (9007199254740991) there are not enough bits to represent every integer, so `+1` and `+2` both round to 9007199254740992 and compare equal. Use `bigint` when whole numbers go that high."
```

## bigint: exact whole numbers, no ceiling

When you need exact whole numbers past the safe limit, use `bigint`. A `bigint` literal ends in `n`, and it keeps full precision however large it gets:

```console runnable
$ cat > big.ts <<'EOF'
const asNumber = 9007199254740993
const asBigint = 9007199254740993n
console.log(asNumber)
console.log(asBigint)
EOF

$ node big.ts
9007199254740992
9007199254740993n
```

The same digits give two results. As a `number`, `9007199254740993` cannot be stored, so it rounds down to `...992`. As a `bigint` (`...993n`), it is exact. The trailing `n` in the output is how Node marks a bigint when it prints one, and it is not part of the value. `bigint` grows to any size, which makes it the right type for large counters, snowflake ids and cryptographic integers.

The cost is that `bigint` is a separate type, and it does not mix with `number`.

## Why the two do not mix

Add a `number` to a `bigint` and the compiler refuses before the program runs:

```console runnable
$ cat > mix.ts <<'EOF'
const a: number = 1
const b: bigint = 1n
console.log(a + b)
EOF

$ tsc --noEmit mix.ts
mix.ts(3,13): error TS2365: Operator '+' cannot be applied to types 'number' and 'bigint'.
```

With `TS2365`, the compiler stops a bug that JavaScript would otherwise throw at runtime:

```console runnable
$ node -e 'console.log(1 + 1n)'
```
```text
TypeError: Cannot mix BigInt and other types, use explicit conversions
```

Mixing them has no single right answer. Should `number + bigint` lose the `bigint`'s precision, or drop the `number`'s fraction? Rather than guess, the language forbids it and makes you convert explicitly, with `Number(b)` one way and `BigInt(a)` the other. TypeScript reports the mistake when you run `tsc`, before the program can throw.

```quiz
id: num-no-mix
question: "You write `a + b` where `a` is a `number` and `b` is a `bigint`. What happens?"
options:
  - "It works, and the result is a `number` with the fraction kept"
  - "It works, and the result is a `bigint` with the fraction dropped"
  - text: "The compiler reports TS2365, and at runtime it would throw a TypeError"
    correct: true
  - "`b` is silently converted to a `number` before the addition"
explain: "`number` and `bigint` do not mix. There is no unambiguous result, so TypeScript rejects `a + b` at compile time (TS2365) and the runtime throws. You must convert explicitly with `Number(b)` or `BigInt(a)` first."
```

```mistakes
- **Storing large ids as `number`.** Database keys, snowflake ids, and timestamps in nanoseconds can exceed `Number.MAX_SAFE_INTEGER` and silently round. Keep them as `bigint` or as `string`.
- **Comparing money as floating-point `number`.** `0.1 + 0.2 !== 0.3`. Work in integer cents, or use a decimal library.
- **Mixing `number` and `bigint` in arithmetic.** It is a type error and a runtime throw. Convert one side explicitly with `Number()` or `BigInt()`.
- **Forgetting the `n` suffix.** `9007199254740993` is a `number` and rounds. `9007199254740993n` is a `bigint` and is exact. The `n` is the only difference.
```

## Practice

```task
id: num-bigint-exact
title: Keep a huge number exact
goal: |
  Work in `~/lab/values-and-primitive-types/numbers`. Write `exact.ts` that prints, on two lines, the value `9007199254740993` first as a plain `number` and then as a `bigint`, so the output shows the rounding. The bigint prints with Node's trailing `n` marker:

  ```
  9007199254740992
  9007199254740993n
  ```
setup: |
  mkdir -p /home/learner/lab/values-and-primitive-types/numbers
hints:
  - 'A plain literal `9007199254740993` is a `number` and will round.'
  - 'Add the `n` suffix (`9007199254740993n`) to make it a `bigint`.'
  - 'Print the number first, then the bigint. Node prints the bigint with a trailing `n`.'
checks:
  - name: The number rounds and the bigint stays exact
    run: cd /home/learner/lab/values-and-primitive-types/numbers && node exact.ts
    expect: |
      9007199254740992
      9007199254740993n
solution: |
  cd ~/lab/values-and-primitive-types/numbers
  cat > exact.ts <<'EOF'
  console.log(9007199254740993)
  console.log(9007199254740993n)
  EOF
  node exact.ts
```

```task
id: num-convert-to-mix
title: Convert before combining
goal: |
  Still in `~/lab/values-and-primitive-types/numbers`, write `combine.ts` with a `number` `count` of `5` and a `bigint` `total` of `1000000000000000000n`. Print their sum as a single `bigint`. The two cannot be added directly, so convert the `number` to a `bigint` first (`BigInt(count)`).

  Printed with `console.log`, a bigint carries the `n` marker, so the output must be `1000000000000000005n`.
setup: |
  mkdir -p /home/learner/lab/values-and-primitive-types/numbers
hints:
  - 'Adding `count + total` directly is a type error, so convert first.'
  - '`BigInt(count)` turns the number into a bigint you can add to `total`.'
  - 'Node prints a bigint with a trailing `n`, so expect `...005n`.'
checks:
  - name: The converted sum is an exact bigint
    run: cd /home/learner/lab/values-and-primitive-types/numbers && node combine.ts
    expect: '1000000000000000005n'
  - name: The file converts with BigInt rather than mixing the types directly
    run: cd /home/learner/lab/values-and-primitive-types/numbers && grep -q 'BigInt(' combine.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/values-and-primitive-types/numbers
  cat > combine.ts <<'EOF'
  const count: number = 5
  const total: bigint = 1000000000000000000n
  console.log(BigInt(count) + total)
  EOF
  node combine.ts
```
