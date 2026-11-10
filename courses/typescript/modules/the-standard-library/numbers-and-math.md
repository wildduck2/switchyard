---
id: numbers-and-math
title: Numbers and Math
summary: "A `number` is a 64-bit float, which you met early — this lesson is the toolbox that comes with it. `Number` carries the statics for turning text into numbers (`Number`, `parseInt`, `parseFloat`) and for asking honest questions about a value (`isNaN`, `isInteger`, `isSafeInteger`), each with a sharp edge: `NaN` is never equal to itself, `parseInt` stops at the first bad character, and `toFixed` hands back a *string*. `Math` carries the functions — rounding, `min`/`max`, roots, `PI`. This lesson walks the pieces you actually reach for, with their traps."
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
    note: "Why the static `Number.isNaN` is the correct test and the global `isNaN` is not — the single most useful distinction in this lesson."
  - title: "MDN: Number.prototype.toFixed"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Number/toFixed
    kind: reference
    note: "Fixed-point formatting, which rounds and returns a string. The reference for the display half of working with numbers."
---

## Turning text into numbers

Three tools convert a string to a number, and they disagree on purpose. `Number(x)` is strict — the *whole* string must be a number or you get `NaN`. `parseInt` and `parseFloat` are lenient — they read a number from the front and stop at the first character that does not fit:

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

`Number("3.14")` is `3.14`, but `Number("abc")` and `Number("42px")` are both `NaN` — the string was not *entirely* a number. `parseInt("42px", 10)` read `42` and stopped at the `p`; `parseFloat("3.14kg")` read `3.14` and stopped at the `k`. Use `Number` when the whole string should be a number and anything else is an error; use `parseInt`/`parseFloat` when you want to pull a number off the front of messier text.

One rule for `parseInt`: **always pass the radix** (the `10`). Without it, `parseInt` guesses the base from the string's prefix — a `"0x"` prefix is read as hexadecimal — which is rarely what you want. `Number.parseInt` and the global `parseInt` are the same function; prefer the `Number.` form so the namespace is explicit.

## NaN is never equal to itself

`NaN` — "not a number" — is what you get from a failed numeric operation, and it has a property that trips everyone: **`NaN` is not equal to `NaN`**. So you cannot test for it with `===`; you need a function. The correct one is `Number.isNaN`, which does no coercion:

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

`NaN === NaN` is `false` — that is why a plain comparison can never find a `NaN`. `Number.isNaN(NaN)` is `true`. `Number.isNaN("abc")` is `false`, because a string is not the `NaN` *value*: `Number.isNaN` checks for `NaN` exactly, without converting its argument. And `Number.isNaN(Number("abc"))` is `true`, because `Number("abc")` first *produced* `NaN`.

There is also an older *global* `isNaN`, and you should not use it, because it coerces its argument to a number before testing. TypeScript even steers you away — pass it a string and the compiler rejects the call:

```console runnable
$ cat > badisnan.ts <<'EOF'
console.log(isNaN("abc"))
EOF

$ tsc --noEmit badisnan.ts
badisnan.ts(1,19): error TS2345: Argument of type 'string' is not assignable to parameter of type 'number'.
```

The global `isNaN` is typed to take a `number`, so `isNaN("abc")` is `TS2345`. And if you forced it past the compiler, it would return a misleading `true` — it coerces `"abc"` to `NaN` first and then reports that the string "is NaN." `Number.isNaN` has neither problem. Always use `Number.isNaN`, never `===` against `NaN`, and never the coercing global.

```quiz
id: nm-isnan
question: "How do you correctly test whether a value `x` is `NaN`?"
options:
  - text: "`Number.isNaN(x)` — `NaN` is not equal to itself, so `===` can't test for it, and the global `isNaN` coerces"
    correct: true
  - "`x === NaN`"
  - "`x == NaN`"
  - "`x === undefined`"
explain: "`NaN` is the only value not equal to itself, so `x === NaN` is always `false`. The global `isNaN` coerces its argument first, giving `true` for non-numbers like `\"abc\"`. `Number.isNaN` does no coercion and is the correct test."
```

## Asking about integers and the safe range

Two more `Number` statics answer questions the type `number` cannot. `Number.isInteger` tells whole from fractional, and `Number.isSafeInteger` tells whether an integer is small enough that a 64-bit float can represent it exactly:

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

`Number.isInteger(5.5)` is `false`. `Number.MAX_SAFE_INTEGER` is `9007199254740991` — the largest integer a float can hold without rounding. `9007199254740993`, two past it, is *not* a safe integer, so `isSafeInteger` returns `false`; a float cannot tell it apart from its neighbor. When you need exact integers past that limit, that is what `bigint` is for — you met it in the module [[values-and-primitive-types]].

## Formatting for display — returns a string

`toFixed` rounds a number to a fixed number of decimal places. The catch that surprises people: it returns a **string**, not a number, because its job is display:

```console runnable
$ cat > fixed.ts <<'EOF'
const shown = (1234.5678).toFixed(2)
EOF

$ tsc --declaration --emitDeclarationOnly fixed.ts

$ cat fixed.d.ts
declare const shown: string;
```

The compiler types `shown` as `string`. That is deliberate — `(0.1 + 0.2).toFixed(2)` gives you the clean `"0.30"` to show a user, but it is text, so you cannot do arithmetic on it without converting back. For locale-aware display with currency and grouping, reach for `Intl.NumberFormat` from the previous lesson instead; `toFixed` is the quick, locale-blind option.

## Math: the function toolbox

`Math` is a namespace of numeric functions and constants — not a constructor, you never write `new Math`. The ones you reach for constantly:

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

`max`/`min` take any number of arguments (spread an array into them with `Math.max(...nums)`). The four roundings differ at the edges: `round` goes to nearest (ties up), `floor` always down, `ceil` always up, and `trunc` drops the fractional part toward zero — note `Math.trunc(-4.7)` is `-4`, while `Math.floor(-4.7)` would be `-5`. `Math.random()` (not shown, since its output is not reproducible) returns a float in `[0, 1)`.

```quiz
id: nm-tofixed-string
question: "What is the type of `(3.14159).toFixed(2)`?"
options:
  - text: "`string` — `toFixed` formats for display and returns text"
    correct: true
  - "`number`"
  - "`\"3.14\"` as a number literal type"
  - "`number | string`"
explain: "`toFixed` returns a `string` (here `\"3.14\"`). It is a display helper, so to use the rounded result in further arithmetic you must convert it back with `Number(...)`."
```

```mistakes
- **Testing `x === NaN`.** Always `false`, because `NaN` is not equal to itself. Use `Number.isNaN(x)`.
- **Using the global `isNaN`.** It coerces its argument, so `isNaN("abc")` is `true` for a string that is not a number at all. `Number.isNaN` is the non-coercing, correct version.
- **Calling `parseInt` without a radix.** `parseInt(s)` guesses the base from the string. Pass `10` (`parseInt(s, 10)`) unless you deliberately want another base.
- **Doing math on `toFixed` output.** It is a string, so `"0.30" + 1` is `"0.301"`. Convert back with `Number(...)` before any arithmetic.
```

## Practice

```task
id: nm-safe-parse
title: Parse a number safely
goal: |
  Work in `~/lab/the-standard-library/numbers`. Write `parse.ts` with a function `toAmount(text: string): number` that converts `text` with `Number(...)` and returns `0` when the result is `NaN` (an unparseable string), otherwise the number.

  Call it with `"42"`, `"3.5"`, and `"oops"`, printing each result. The output must be exactly:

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
  Still in `~/lab/the-standard-library/numbers`, write `stats.ts` that takes the array `[4, 8, 15, 16, 23, 42]`, and prints the max with `Math.max`, then the average rounded to two decimals with `toFixed(2)`.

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
