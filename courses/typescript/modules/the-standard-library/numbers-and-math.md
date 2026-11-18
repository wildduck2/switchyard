---
id: numbers-and-math
title: Numbers and Math
summary: "A `number` is a 64-bit float, as you saw early in the course. This lesson covers the tools that come with it. `Number` holds the functions for turning text into numbers (`Number`, `parseInt`, `parseFloat`) and for testing a value (`isNaN`, `isInteger`, `isSafeInteger`). Each has a catch. `NaN` is never equal to itself, `parseInt` stops at the first character it cannot read, and `toFixed` returns a string. `Math` holds the numeric functions and constants, such as rounding, `min`/`max`, roots and `PI`. This lesson walks through the ones you will use most, with their traps."
minutes: 25
objectives:
  - "Convert text to a number with `Number`, `parseInt` and `parseFloat`"
  - "Test for `NaN` with `Number.isNaN`, and know why `NaN === NaN` is `false`"
  - "Check for integers and the safe range with `Number.isInteger` and `Number.isSafeInteger`"
  - "Format a number for display with `toFixed`, and know it returns a `string`"
  - "Use the common `Math` functions and constants"
sources:
  - title: "MDN: Number"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Number
  - title: "MDN: Math"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Math
resources:
  - title: "MDN: Number.isNaN"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Number/isNaN
    kind: docs
    note: "Why the static `Number.isNaN` is the correct test and the global `isNaN` is not. It is the most useful distinction in this lesson."
  - title: "MDN: Number.prototype.toFixed"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Number/toFixed
    kind: reference
    note: "Fixed-point formatting, which rounds and returns a string. The reference for the display half of working with numbers."
---

## Turning text into numbers

Three tools convert a string to a number, and they differ on purpose. `Number(x)` is strict. The whole string must be a number, or you get `NaN`. `parseInt` and `parseFloat` are lenient. They read a number from the front and stop at the first character that does not fit:

```console runnable
$ mkdir -p ~/lab/the-standard-library/numbers

$ cd ~/lab/the-standard-library/numbers

$ cat > convert.ts <<'EOF'
console.log(Number("3.14"))
console.log(Number("abc"))
console.log(Number("42px"))
console.log(Number.parseInt("42px", 10))
console.log(Number.parseFloat("3.14kg"))
EOF

$ node convert.ts
3.14
NaN
NaN
42
3.14
```

`Number("3.14")` is `3.14`, but `Number("abc")` and `Number("42px")` are both `NaN`, because neither string is entirely a number. `parseInt("42px", 10)` read `42` and stopped at the `p`, and `parseFloat("3.14kg")` read `3.14` and stopped at the `k`. Use `Number` when the whole string should be a number and anything else is an error. Use `parseInt` or `parseFloat` to pull a number off the front of messier text. `Number` has one lenient corner: it trims whitespace, so `Number(" 42 ")` is `42`, and an empty or all-space string becomes `0`, not `NaN`.

Always pass `parseInt` the radix, the `10`. Without it, `parseInt` picks the base from the string's prefix, so `parseInt("0x1A")` reads hexadecimal and returns `26`. `Number.parseInt` and the global `parseInt` are the same function. This course writes the `Number.` form so the namespace is explicit.

## NaN is never equal to itself

`NaN` (not a number) is what you get from a failed numeric operation, and it is not equal to itself, not even to another `NaN`. So you cannot test for it with `===`, and you need a function instead. The correct one is `Number.isNaN`, which does no coercion:

```console runnable
$ cat > nan.ts <<'EOF'
console.log(NaN === NaN)
console.log(Number.isNaN(NaN))
console.log(Number.isNaN("abc"))
console.log(Number.isNaN(Number("abc")))
EOF

$ node nan.ts
false
true
false
true
```

`NaN === NaN` is `false`, so a plain comparison can never find a `NaN`. `tsc` reports that first line as `TS2845`, as [[variables-and-operators]] showed. `Number.isNaN(NaN)` is `true`. `Number.isNaN("abc")` is `false`, because a string is not the `NaN` value. `Number.isNaN` checks for `NaN` exactly, without converting its argument. `Number.isNaN(Number("abc"))` is `true`, because `Number("abc")` produced `NaN` first.

There is also an older global `isNaN`, and you should not use it, because it converts its argument to a number before testing. TypeScript steers you away from it. Pass it a string and the compiler rejects the call:

```console runnable
$ cat > badisnan.ts <<'EOF'
console.log(isNaN("abc"))
EOF

$ tsc --noEmit badisnan.ts
badisnan.ts(1,19): error TS2345: Argument of type 'string' is not assignable to parameter of type 'number'.
```

The global `isNaN` is typed to take a `number`, so `isNaN("abc")` is `TS2345`. If you forced it past the compiler, it would return a misleading `true`, because it converts `"abc"` to `NaN` first and then reports that the string is `NaN`. `Number.isNaN` has neither problem. Use `Number.isNaN`, never `===` against `NaN` and never the converting global.

```quiz
id: nm-isnan
question: "How do you correctly test whether a value `x` is `NaN`?"
options:
  - text: "`Number.isNaN(x)`, because `NaN` is not equal to itself and the global `isNaN` converts its argument"
    correct: true
  - "`x === NaN`, because `===` compares values exactly"
  - "`x == NaN`, because loose equality converts `x` first"
  - "`x === undefined`, because a failed number is `undefined`"
explain: "`NaN` is the only value not equal to itself, so `x === NaN` is always `false`. The global `isNaN` coerces its argument first, giving `true` for non-numbers like `\"abc\"`. `Number.isNaN` does no coercion and is the correct test."
```

## Asking about integers and the safe range

Two more `Number` functions answer questions the type `number` cannot. `Number.isInteger` tells whole numbers from fractions, and `Number.isSafeInteger` tells whether an integer is small enough for a 64-bit float to represent it exactly:

```console runnable
$ cat > ints.ts <<'EOF'
console.log(Number.isInteger(5))
console.log(Number.isInteger(5.5))
console.log(Number.MAX_SAFE_INTEGER)
console.log(Number.isSafeInteger(9007199254740991))
console.log(Number.isSafeInteger(9007199254740993))
EOF

$ node ints.ts
true
false
9007199254740991
true
false
```

`Number.isInteger(5.5)` is `false`. `Number.MAX_SAFE_INTEGER` is `9007199254740991`, and up to that value every integer is stored exactly. The literal `9007199254740993`, two past it, cannot even be stored. It rounds to `9007199254740992`, which is not a safe integer, so `isSafeInteger` returns `false`. For exact integers past that limit, use `bigint`, which you met in [[values-and-primitive-types]].

## toFixed returns a string

`toFixed` rounds a number to a fixed number of decimal places. It returns a string, not a number, because its job is display:

```console runnable
$ cat > fixed.ts <<'EOF'
const shown = (1234.5678).toFixed(2)
EOF

$ tsc --declaration --emitDeclarationOnly fixed.ts

$ cat fixed.d.ts
declare const shown: string;
```

The compiler types `shown` as `string`, on purpose. `(0.1 + 0.2).toFixed(2)` gives you a clean `"0.30"` to show a user, but it is text, so you cannot do arithmetic on it without converting it back. For display that follows a locale, with currency and grouping, use `Intl.NumberFormat` from the previous lesson. `toFixed` is the quick option that ignores locale.

## Math: the function toolbox

`Math` is a namespace of numeric functions and constants, not a constructor, so you never write `new Math`. These are the ones you will use most:

```console runnable
$ cat > math.ts <<'EOF'
console.log(Math.max(3, 1, 4, 1, 5))
console.log(Math.min(3, 1, 4, 1, 5))
console.log(Math.round(2.5))
console.log(Math.floor(2.9))
console.log(Math.ceil(2.1))
console.log(Math.trunc(-4.7))
console.log(Math.abs(-5))
console.log(Math.sqrt(144))
console.log(Math.PI)
EOF

$ node math.ts
5
1
3
2
3
-4
5
12
3.141592653589793
```

`max` and `min` take any number of arguments, and you can spread an array into them with `Math.max(...nums)`. The four roundings differ at the edges. `round` goes to the nearest integer, with ties going up toward positive infinity, so `Math.round(-2.5)` is `-2`. `floor` always goes down, `ceil` always goes up and `trunc` drops the fraction, moving toward zero. So `Math.trunc(-4.7)` is `-4`, while `Math.floor(-4.7)` would be `-5`. `Math.random()` returns a float in `[0, 1)`. It is not shown, because its output changes on every run.

```quiz
id: nm-tofixed-string
question: "What is the type of `(3.14159).toFixed(2)`?"
options:
  - text: "`string`, because `toFixed` formats for display and returns text"
    correct: true
  - "`number`, because rounding a number gives a number"
  - "The literal type `\"3.14\"`, because the compiler works out the rounded text"
  - "`number | string`, because the result depends on the input"
explain: "`toFixed` returns a `string` (here `\"3.14\"`). It is a display helper, so to use the rounded result in further arithmetic you must convert it back with `Number(...)`."
```

```mistakes
- **Testing `x === NaN`.** It is always `false`, because `NaN` is not equal to itself, and `tsc` reports it as `TS2845`. Use `Number.isNaN(x)`.
- **Using the global `isNaN`.** It converts its argument, so `isNaN("abc")` is `true` for a string that is not a number at all. `Number.isNaN` does no conversion and is the correct test.
- **Calling `parseInt` without a radix.** `parseInt(s)` picks the base from the string's prefix. Pass `10`, as in `parseInt(s, 10)`, unless you want another base.
- **Doing math on `toFixed` output.** It is a string, so `"0.30" + 1` is `"0.301"`. Convert back with `Number(...)` before any arithmetic.
```

## Practice

```task
id: nm-safe-parse
title: Parse a number safely
goal: |
  Work in `~/lab/the-standard-library/numbers`. Write `parse.ts` with a function `toAmount(text: string): number` that converts `text` with `Number(...)` and returns `0` when the result is `NaN` (a string that does not parse) and the number otherwise.

  Call it with `"42"`, `"3.5"` and `"oops"`, printing each result. The output must be exactly:

  ```
  42
  3.5
  0
  ```
setup: |
  mkdir -p /home/learner/lab/the-standard-library/numbers
hints:
  - 'Convert with `const n = Number(text)`.'
  - 'Guard with `Number.isNaN(n)` and return `0` when it is NaN.'
  - 'Do not use the global `isNaN` or `=== NaN`.'
checks:
  - name: It parses valid numbers and falls back to 0 on junk
    run: cd /home/learner/lab/the-standard-library/numbers && node parse.ts
    expect: |
      42
      3.5
      0
  - name: It uses Number.isNaN
    run: cd /home/learner/lab/the-standard-library/numbers && grep -q 'Number.isNaN' parse.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-standard-library/numbers
  cat > parse.ts <<'EOF'
  function toAmount(text: string): number {
    const n = Number(text)
    return Number.isNaN(n) ? 0 : n
  }
  console.log(toAmount("42"))
  console.log(toAmount("3.5"))
  console.log(toAmount("oops"))
  EOF
  node parse.ts
```

```task
id: nm-round-and-show
title: Round, then format
goal: |
  Still in `~/lab/the-standard-library/numbers`, write `stats.ts` that takes the array `[4, 8, 15, 16, 23, 42]` and prints the maximum with `Math.max`, then the average rounded to two decimals with `toFixed(2)`.

  The sum is 108 and the average is 18, so the output must be exactly:

  ```
  42
  18.00
  ```
setup: |
  mkdir -p /home/learner/lab/the-standard-library/numbers
hints:
  - 'Spread the array into `Math.max(...nums)`.'
  - 'Sum with `reduce`, divide by `nums.length`, then `.toFixed(2)`.'
  - '`toFixed(2)` on 18 gives the string `"18.00"`.'
checks:
  - name: It prints the max and the two-decimal average
    run: cd /home/learner/lab/the-standard-library/numbers && node stats.ts
    expect: |
      42
      18.00
  - name: It uses Math.max and toFixed
    run: cd /home/learner/lab/the-standard-library/numbers && grep -q 'Math.max' stats.ts && grep -q 'toFixed' stats.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-standard-library/numbers
  cat > stats.ts <<'EOF'
  const nums = [4, 8, 15, 16, 23, 42]
  console.log(Math.max(...nums))
  const avg = nums.reduce((a, b) => a + b, 0) / nums.length
  console.log(avg.toFixed(2))
  EOF
  node stats.ts
```
