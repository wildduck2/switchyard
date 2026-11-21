---
id: boolean-and-truthiness
title: Boolean and truthiness
summary: "The `boolean` type has two values, `true` and `false`, and comparisons produce them. JavaScript also treats every value as true or false when it needs a yes or no answer, as in an `if`, a `&&` or a `!`. This is called truthiness. The list of falsy values is short and worth learning by heart, because values that are not on it, such as an empty array or the string `\"0\"`, are easy to get wrong."
minutes: 25
objectives:
  - Write `boolean` values and produce them with comparisons
  - List the falsy values and explain that everything else is truthy
  - Predict how a value coerces in an `if`, `&&`, `||`, or `!`
  - Know that `&&` and `||` return an operand, not always a boolean
  - Coerce a value to a real boolean on purpose
sources:
  - title: "TypeScript Handbook: Everyday Types (boolean)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#the-primitives-string-number-and-boolean
  - title: "MDN: Truthy"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Truthy
  - title: "MDN: Falsy"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Falsy
resources:
  - title: "MDN: Boolean"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Boolean
    kind: reference
    note: "The `Boolean()` function and the `!!` idiom turn any value into a real `true`/`false`. Use them when you need an actual boolean rather than a truthy operand."
  - title: "MDN: Logical AND and OR"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Logical_AND
    kind: reference
    note: "Why `&&` and `||` return one of their operands rather than a plain true/false, and how the fallback and guard patterns you will write every day rely on that."
---

## Booleans and comparisons

The `boolean` type has two values: `true` and `false`. You write them directly, and comparison operators produce them:

```console runnable
$ mkdir -p ~/lab/values-and-primitive-types/booleans

$ cd ~/lab/values-and-primitive-types/booleans

$ cat > compare.ts <<'EOF'
const ready = true
console.log(ready)
console.log(3 > 2)
console.log(3 === 3)
console.log(3 < 2)
EOF

$ node compare.ts
true
true
true
false
```

`>`, `===`, `<` and the other comparison operators return a `boolean`. Use `===`, the strict equality operator, rather than `==`. The last section explains why.

## Truthiness: every value is true-ish or false-ish

This is where JavaScript differs from stricter languages. When a value appears where a boolean is expected, such as the condition of an `if`, the operand of `!`, or either side of `&&` or `||`, it is *coerced* to a boolean. Every value is either *truthy* (it coerces to `true`) or *falsy* (it coerces to `false`).

The falsy values are a short, fixed list. Memorize it, because everything not on it is truthy:

```console runnable
$ cat > falsy.ts <<'EOF'
const show = (v: unknown) => String(v) + " -> " + (v ? "truthy" : "falsy")
console.log(show(false))
console.log(show(0))
console.log(show(0n))
console.log(show(""))
console.log(show(null))
console.log(show(undefined))
console.log(show(NaN))
EOF

$ node falsy.ts
false -> falsy
0 -> falsy
0 -> falsy
 -> falsy
null -> falsy
undefined -> falsy
NaN -> falsy
```

These seven values are the falsy ones: `false`, `0`, `0n`, `""` (the empty string), `null`, `undefined` and `NaN`. Add `-0`, the negative zero, and the list is complete. In the output, the blank line is the empty string printing as nothing, and the second `0` line is `0n`, because `String(0n)` drops the `n`. Everything else is truthy: every non-empty string, every non-zero number, and every object and array.

## The ones that surprise people

The traps are values that seem as if they should be falsy but are not:

```console runnable
$ cat > truthy.ts <<'EOF'
const show = (v: unknown) => String(v) + " -> " + (v ? "truthy" : "falsy")
console.log(show("0"))
console.log(show("false"))
console.log(show([]))
console.log(show(-1))
EOF

$ node truthy.ts
0 -> truthy
false -> truthy
 -> truthy
-1 -> truthy
```

The string `"0"` is truthy because it is not empty, and only the empty string is falsy. The string `"false"` is truthy for the same reason. An empty array `[]` is truthy, because every object is truthy and an array is an object. And `-1` is truthy, because `0` is falsy and negative numbers are not. These four cause real bugs. A form field that reads `"0"` passes an `if (value)` check even though the user typed zero. To test whether an array has elements, use `if (array.length)`, never `if (array)`.

```quiz
id: bool-empty-array
question: "Is an empty array `[]` truthy or falsy?"
options:
  - text: "Truthy: every object, including an array, is truthy"
    correct: true
  - "Falsy: it has no elements"
  - It throws in a boolean context
  - It depends on strict mode
explain: "Only the falsy values listed in the lesson coerce to false. Arrays are objects, and no object is on that list, so `[]` is truthy. To test for an empty array, check `array.length === 0`, not the array itself."
```

```quiz
id: bool-string-zero
question: "In `if (\"0\") { ... }`, does the block run?"
options:
  - text: "Yes: `\"0\"` is a non-empty string, which is truthy"
    correct: true
  - "No: `\"0\"` is zero, which is falsy"
  - It throws
  - Only in strict mode
explain: "The only falsy string is the empty string `\"\"`. `\"0\"` has a character in it, so it is truthy and the block runs. This matters when a value arrives as text, so parse it to a number before testing it."
```

## && and || return an operand

`&&` and `||` have one more surprise, and a useful one. They do not return `true` or `false`. They return one of their operands, chosen by truthiness:

```console runnable
$ cat > logic.ts <<'EOF'
console.log("" || "fallback")
console.log(0 || 42)
console.log("set" && "second")
EOF

$ node logic.ts
fallback
42
second
```

`||` returns the first truthy operand, or the last one if none is truthy. `"" || "fallback"` is `"fallback"` because `""` is falsy, and this is the usual way to supply a default. `&&` returns the first falsy operand, or the last one if none is falsy. `"set" && "second"` is `"second"`, because `"set"` is truthy, so it moves on to the next operand. That is what lets you write `const display = input || "anonymous"` and `user && user.name`.

```console runnable
$ tsc --noEmit logic.ts
logic.ts(1,13): error TS2873: This kind of expression is always falsy.
logic.ts(3,13): error TS2872: This kind of expression is always truthy.
```

`node` runs the file, but `tsc` rejects two of its lines. `TS2873` says the `""` is always falsy, and `TS2872` says the `"set"` is always truthy. An operand whose truthiness can never change is almost always a mistake, so the compiler reports it. The literals are there only to show what each operator returns. In real code the left side is a variable. `0 || 42` passes, because `true`, `false`, `0` and `1` are exempt. Loops such as `while (true)` use them on purpose.

For a default that applies only when a value is null or undefined, there is the `??` operator, covered in the next lesson.

When you need a real `boolean` from any value, coerce it with `Boolean(x)` or the double-bang `!!x`:

```console runnable
$ node -e 'console.log(Boolean("text"), !!"", !!"0")'
true false true
```

## Strict equality, not loose

Use `===` (strict), not `==` (loose). Loose `==` coerces its operands before comparing, which gives surprising results:

```console runnable
$ node -e 'console.log(0 == ""); console.log(0 === "")'
true
false
```

`0 == ""` is `true` because `==` coerces both sides and treats the empty string as `0`. `0 === ""` is `false`, the sensible answer, because a number is not a string. Use `===` and `!==`. Strict equality says what you mean, and loose equality only adds coercion rules to remember.

```mistakes
- **Testing an array with `if (array)`.** Every array is truthy, empty or not. Use `if (array.length)` to ask whether it has elements.
- **Assuming `"0"` or `"false"` is falsy.** Only the empty string is falsy. Any non-empty string is truthy, so parse text to a number or boolean before testing it.
- **Expecting `&&`/`||` to return `true`/`false`.** They return an operand, so `0 || 42` is `42`, not `true`. That is useful once you expect it.
- **Using `==` instead of `===`.** Loose equality coerces first, so `0 == ""` is `true`. Use strict `===`/`!==` everywhere.
```

## Practice

```task
id: bool-classify
title: Sort values by truthiness
goal: |
  Work in `~/lab/values-and-primitive-types/booleans`. Write `classify.ts` that prints, one per line and in this exact order, whether each of these values is truthy or falsy: the empty string `""`, the string `"0"`, the number `0`, and an empty array `[]`.

  The output must be exactly:

  ```
  falsy
  truthy
  falsy
  truthy
  ```
setup: |
  mkdir -p /home/learner/lab/values-and-primitive-types/booleans
hints:
  - 'A ternary reads cleanly: `value ? "truthy" : "falsy"`.'
  - 'Only the empty string is falsy, so `"0"` is truthy.'
  - 'An empty array is truthy.'
checks:
  - name: Each value is classified correctly in order
    run: cd /home/learner/lab/values-and-primitive-types/booleans && node classify.ts
    expect: |
      falsy
      truthy
      falsy
      truthy
solution: |
  cd ~/lab/values-and-primitive-types/booleans
  cat > classify.ts <<'EOF'
  const t = (v: unknown) => (v ? "truthy" : "falsy")
  console.log(t(""))
  console.log(t("0"))
  console.log(t(0))
  console.log(t([]))
  EOF
  node classify.ts
```

```task
id: bool-fallback
title: Use || for a default
goal: |
  Still in `~/lab/values-and-primitive-types/booleans`, write `default.ts` with a function `displayName(input: string)` that returns `input` when it is a non-empty string, and the string `"anonymous"` when `input` is empty, using the `||` fallback pattern in one line.

  Call it with `""` and with `"Ada"` and print both results:

  ```
  anonymous
  Ada
  ```
setup: |
  mkdir -p /home/learner/lab/values-and-primitive-types/booleans
hints:
  - '`return input || "anonymous"` returns the first truthy operand.'
  - 'An empty string is falsy, so it falls through to `"anonymous"`.'
  - 'Print the empty-input call first.'
checks:
  - name: The empty input falls back and the real name passes through
    run: cd /home/learner/lab/values-and-primitive-types/booleans && node default.ts
    expect: |
      anonymous
      Ada
solution: |
  cd ~/lab/values-and-primitive-types/booleans
  cat > default.ts <<'EOF'
  function displayName(input: string) {
    return input || "anonymous"
  }
  console.log(displayName(""))
  console.log(displayName("Ada"))
  EOF
  node default.ts
```
