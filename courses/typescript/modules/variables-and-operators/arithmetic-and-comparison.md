---
id: arithmetic-and-comparison
title: Arithmetic and comparison
summary: "The arithmetic operators mostly do what you expect, with two exceptions. Division keeps the fraction, because every `number` is a float, and `+` means string concatenation as soon as either side is a string. The comparison operators come with a firmer rule: use `===`, never `==`, because loose equality coerces its operands and gives surprising answers. This lesson covers both, plus `NaN`, which is not equal to itself, and `Object.is` for the two cases where `===` surprises people."
minutes: 25
objectives:
  - "Use the arithmetic operators, including `**` and `%`, and unary `+` to coerce"
  - "Explain why `+` concatenates when either operand is a string"
  - "Know that the compiler blocks arithmetic on strings other than `+`"
  - "Always use `===` over `==`, and say what loose equality coerces"
  - "Handle `NaN`, which is not equal to itself, and know when to use `Object.is`"
sources:
  - title: "MDN: Expressions and operators"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators
  - title: "MDN: Equality comparisons and sameness"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Equality_comparisons_and_sameness
  - title: "MDN: Strict equality (===)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Strict_equality
resources:
  - title: "MDN: Object.is()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/is
    kind: reference
    note: "The same-value comparison, which handles the two cases where `===` surprises people, `NaN` and signed zero. Use it when you need `NaN === NaN` to be true or `-0` and `0` to be distinct."
  - title: "MDN: Exponentiation (**)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Exponentiation
    kind: docs
    note: "The power operator, newer than the others, and its right-to-left associativity. Read it if you have not used the operator before."
---

## The arithmetic operators

Addition, subtraction, multiplication and division are `+`, `-`, `*` and `/`. Two more are `%`, the remainder, and `**`, exponentiation. Every `number` is a floating-point value, as [[values-and-primitive-types]] showed, so division does not round to an integer:

```console runnable
$ mkdir -p ~/lab/variables-and-operators/operators

$ cd ~/lab/variables-and-operators/operators

$ cat > math.ts <<'EOF'
console.log(7 / 2)
console.log(7 % 3)
console.log(2 ** 10)
console.log(-5 + 3)
EOF

$ node math.ts
3.5
1
1024
-2
```

`7 / 2` is `3.5`, not `3`, because there is no separate integer type and division keeps the fraction. `7 % 3` is `1`, the remainder after dividing. `2 ** 10` is `1024`, two to the tenth. For integer division, round the result yourself with `Math.floor(7 / 2)` or `Math.trunc`.

## Unary + coerces to number

A single `+` in front of a value is the *unary plus* operator. It coerces whatever follows to a `number`. It is the shortest way to turn a numeric string into a number, and it produces `NaN` when the text is not numeric:

```console runnable
$ cat > unary.ts <<'EOF'
console.log(+"42")
console.log(+"duck")
EOF

$ node unary.ts
42
NaN
```

`+"42"` is the number `42`. `+"duck"` is `NaN`, "not a number", because `"duck"` is not numeric. `NaN` is itself a `number`, the value arithmetic produces when it has no sensible answer.

## + is also string concatenation

The `+` operator has an overload to keep in mind. It means addition when both sides are numbers and string concatenation as soon as either side is a string. If one operand is a string, the other is coerced to a string and the two are joined:

```console runnable
$ cat > concat.ts <<'EOF'
console.log("a" + 1)
console.log(1 + "2")
EOF

$ node concat.ts
a1
12
```

`"a" + 1` is `"a1"`, and `1 + "2"` is `"12"`, not `3`. The number was turned into text and joined on. This causes bugs when a value you thought was a number arrived as a string. `"1" + "2"` is `"12"`, a frequent surprise with form inputs. Convert first with `Number(x)` or unary `+`.

The other arithmetic operators do not have this overload, and TypeScript stops you from using them on a string at all:

```console runnable
$ cat > minus.ts <<'EOF'
const x = "5" - 1
console.log(x)
EOF

$ tsc --noEmit minus.ts
minus.ts(1,11): error TS2362: The left-hand side of an arithmetic operation must be of type 'any', 'number', 'bigint' or an enum type.
```

Plain JavaScript would coerce `"5"` to `5` and quietly give `4`, but TypeScript treats string arithmetic as the mistake it usually is. `TS2362` says a `-` needs a number on its left. Only `+` is overloaded for strings. Every other arithmetic operator needs numbers, and the compiler enforces it.

```quiz
id: ac-plus-overload
question: "What does `1 + \"2\"` evaluate to?"
options:
  - text: "`\"12\"`"
    correct: true
  - "`3`"
  - "`\"3\"`"
  - "A type error"
explain: "`+` means concatenation whenever either operand is a string, so the number `1` is coerced to `\"1\"` and joined to `\"2\"`, giving `\"12\"`. Convert the string to a number first if you meant to add."
```

## Comparison, and why === not ==

The ordering operators (`<`, `>`, `<=`, `>=`) hold no surprises. Equality is where the trouble is. JavaScript has two equality operators, and you should use only one of them. `===` (strict) compares without coercion, and `==` (loose) coerces its operands first, which gives surprising results:

```console runnable
$ cat > equality.ts <<'EOF'
console.log(0 == "")
console.log(0 === "")
console.log("1" == 1)
console.log(null == undefined)
console.log(null === undefined)
EOF

$ node equality.ts
true
false
true
true
false
```

Look at the pairs. `0 == ""` is `true` because `==` coerces the empty string to `0`, while `0 === ""` is `false`. `"1" == 1` is `true` because the string is coerced to a number. Loose equality is sometimes used on purpose for `null == undefined`, which is `true`, as a quick test for either kind of nothing. Even that is clearer written out. Use `===` and `!==` everywhere, because what `==` saves you is never worth the bugs it causes.

TypeScript helps by refusing a comparison between types that can never be equal:

```console runnable
$ cat > compare.ts <<'EOF'
console.log("1" == 1)
EOF

$ tsc --noEmit compare.ts
compare.ts(1,13): error TS2367: This comparison appears to be unintentional because the types 'string' and 'number' have no overlap.
```

`TS2367` catches a comparison between a `string` and a `number`. Even with `==`, the compiler flags it as almost certainly a mistake.

## NaN, and Object.is

Two comparisons surprise even people who know to use `===`. The first is `NaN`, which is the only value in the language not equal to itself:

```console runnable
$ cat > nan.ts <<'EOF'
console.log(NaN === NaN)
console.log(Number.isNaN(NaN))
console.log(-0 === 0)
console.log(Object.is(-0, 0))
console.log(Object.is(NaN, NaN))
EOF

$ node nan.ts
false
true
true
false
true
```

`NaN === NaN` is `false`, so you can never test for `NaN` with `===`. Use `Number.isNaN(x)`, which is `true` here. The second surprise is signed zero. `-0 === 0` is `true`, which is usually what you want, but it hides the sign. `Object.is` is the "same value" comparison that handles both. `Object.is(-0, 0)` is `false`, because it keeps the signs apart, and `Object.is(NaN, NaN)` is `true`, because it treats `NaN` as equal to itself. Use `===` by default, and `Object.is` only in the rare case where these two distinctions matter.

```console runnable
$ tsc --noEmit nan.ts
nan.ts(1,13): error TS2845: This condition will always return 'false'.
```

`tsc` catches the first line for you. `TS2845` reports that `NaN === NaN` will always be `false`. The other four lines pass.

```quiz
id: ac-nan
question: "How do you test whether a value `x` is `NaN`?"
options:
  - text: "`Number.isNaN(x)`"
    correct: true
  - "`x === NaN`"
  - "`x == NaN`"
  - "`typeof x === \"nan\"`"
explain: "`NaN` is the only value not equal to itself, so `x === NaN` is always `false`. `Number.isNaN(x)` is the reliable test. `Object.is(x, NaN)` works too."
```

```mistakes
- **Using `==` instead of `===`.** Loose equality coerces first, so `0 == ""` is `true`. Use strict `===` and `!==` everywhere. The compiler also flags a comparison that can never be true with `TS2367`.
- **Expecting `+` to add when a string is involved.** `1 + "2"` is `"12"`, because only `+` is overloaded for strings. Convert with `Number(x)` before adding user input.
- **Testing for `NaN` with `===`.** `NaN === NaN` is `false`, and `tsc` reports the comparison as `TS2845`. Use `Number.isNaN(x)`.
- **Assuming `/` gives an integer.** `7 / 2` is `3.5`, because there is no integer division. Use `Math.floor` or `Math.trunc` when you want a whole number.
```

## Practice

```task
id: ac-remainder
title: Even or odd with the remainder
goal: |
  Work in `~/lab/variables-and-operators/operators`. Write `parity.ts` with a function `parity(n: number)` that returns the string `"even"` when `n` is even and `"odd"` when it is odd, using the remainder operator `%`. Call it with `4` then `7` and print both:

  ```
  even
  odd
  ```
setup: |
  mkdir -p /home/learner/lab/variables-and-operators/operators
hints:
  - 'A number is even when `n % 2 === 0`.'
  - 'Use strict `===`, not `==`.'
  - 'Print the `4` call first.'
checks:
  - name: Even and odd are reported correctly
    run: cd /home/learner/lab/variables-and-operators/operators && node parity.ts
    expect: |
      even
      odd
  - name: It uses the remainder operator and strict equality
    run: cd /home/learner/lab/variables-and-operators/operators && grep -q '% 2' parity.ts && grep -q '===' parity.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/variables-and-operators/operators
  cat > parity.ts <<'EOF'
  function parity(n: number): string {
    return n % 2 === 0 ? "even" : "odd"
  }
  console.log(parity(4))
  console.log(parity(7))
  EOF
  node parity.ts
```

```task
id: ac-coerce-input
title: Add two numeric strings correctly
goal: |
  Still in `~/lab/variables-and-operators/operators`, write `sum.ts` that has two numeric *strings*, `"20"` and `"22"`, converts each to a `number`, adds them, and prints the numeric total, not the concatenation. Because `"20" + "22"` would be `"2022"`, you must convert first (with `Number(...)` or unary `+`).

  The output must be:

  ```
  42
  ```
setup: |
  mkdir -p /home/learner/lab/variables-and-operators/operators
hints:
  - '`"20" + "22"` concatenates to `"2022"`, so convert before adding.'
  - '`Number("20")` or `+"20"` gives the number `20`.'
  - 'Add the two converted numbers and print the result.'
checks:
  - name: The converted numbers add to 42
    run: cd /home/learner/lab/variables-and-operators/operators && node sum.ts
    expect: '42'
solution: |
  cd ~/lab/variables-and-operators/operators
  cat > sum.ts <<'EOF'
  const a = "20"
  const b = "22"
  console.log(Number(a) + Number(b))
  EOF
  node sum.ts
```
