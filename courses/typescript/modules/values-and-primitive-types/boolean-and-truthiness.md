---
id: boolean-and-truthiness
title: Boolean and truthiness
summary: "The `boolean` type has two values, `true` and `false`, and comparisons produce them. But JavaScript also treats every value as true-ish or false-ish when it needs a yes/no answer — in an `if`, a `&&`, a `!`. This coercion is called truthiness, and the exact list of falsy values is short and worth memorizing, because the ones that are NOT on it — an empty array, the string `\"0\"` — trip up everyone at least once."
minutes: 25
objectives:
  - Write `boolean` values and produce them with comparisons
  - List the falsy values and explain that everything else is truthy
  - Predict how a value coerces in an `if`, `&&`, `||`, or `!`
  - Know that `&&` and `||` return an operand, not always a boolean
  - Coerce a value to a real boolean on purpose
sources:
  - title: "TypeScript Handbook: Everyday Types — boolean"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#the-primitives-string-number-and-boolean
  - title: "MDN: Truthy"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Truthy
  - title: "MDN: Falsy"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Falsy
resources:
  - title: "MDN: Boolean"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Boolean
    kind: reference
    note: "The `Boolean()` function and the `!!` idiom for turning any value into a real `true`/`false`. Reach for it when you need an actual boolean rather than a truthy operand."
  - title: "MDN: Logical AND and OR"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Logical_AND
    kind: reference
    note: "Why `&&` and `||` return one of their operands rather than a plain true/false, and how that powers the fallback and guard patterns you will write every day."
---

## Booleans and comparisons

The `boolean` type has exactly two values: `true` and `false`. You write them directly, and comparison operators produce them:

```console runnable
$ mkdir -p ~/lab/values-and-primitive-types/booleans

$ cd ~/lab/values-and-primitive-types/booleans

$ cat > compare.ts <<'EOF'
const ready = true
console.log(ready)
console.log(3 > 2)
console.log(3 === 3)
console.log("a" === "b")
EOF

$ node compare.ts
true
true
true
false
```

`>`, `===`, `<`, and the rest hand back a `boolean`. (Use `===`, the strict equality operator, not `==` — the last section says why.)

## Truthiness: every value is true-ish or false-ish

Here is the thing that makes JavaScript different from stricter languages. When a value appears where a boolean is expected — the condition of an `if`, the operand of `!`, either side of `&&` or `||` — it is **coerced** to a boolean. Every value is either **truthy** (coerces to `true`) or **falsy** (coerces to `false`).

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

That is the whole list: **`false`, `0` (and `-0` and `0n`), `""` (the empty string), `null`, `undefined`, and `NaN`.** Seven values. (The blank line in the output is the empty string printing as nothing.) Everything else — every non-empty string, every non-zero number, every object and array — is truthy.

## The ones that surprise people

The traps are the values that *feel* like they should be falsy but are not:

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

The string `"0"` is truthy — it is a non-empty string, and only the *empty* string is falsy. The string `"false"` is truthy for the same reason. An empty array `[]` is truthy, because every object is truthy, and an array is an object. And `-1` is truthy, because only `0` is falsy, not "negative." These four catch people constantly: a form field that reads `"0"` passes an `if (value)` check even though the user typed zero, and `if (array.length)` is how you test for an empty array, never `if (array)`.

```quiz
id: bool-empty-array
question: "Is an empty array `[]` truthy or falsy?"
options:
  - text: Truthy — every object, including an array, is truthy
    correct: true
  - Falsy, because it has no elements
  - It throws in a boolean context
  - It depends on strict mode
explain: "Only the seven falsy values coerce to false; arrays are objects and never appear on that list, so `[]` is truthy. To test for an empty array, check `array.length === 0`, not the array itself."
```

```quiz
id: bool-string-zero
question: "In `if (\"0\") { ... }`, does the block run?"
options:
  - text: "Yes — `\"0\"` is a non-empty string, which is truthy"
    correct: true
  - "No — `\"0\"` is zero, which is falsy"
  - It throws
  - Only in strict mode
explain: "The only falsy string is the empty string `\"\"`. `\"0\"` has a character in it, so it is truthy and the block runs. This bites when a value comes in as text — parse it to a number before testing."
```

## && and || return an operand

One more surprise, and a useful one: `&&` and `||` do not return `true` or `false`. They return *one of their operands*, chosen by truthiness:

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

`||` returns the first **truthy** operand (or the last one): `"" || "fallback"` is `"fallback"` because `""` is falsy. This is the classic fallback-default pattern. `&&` returns the first **falsy** operand (or the last one): `"set" && "second"` is `"second"` because `"set"` is truthy so it moves on. These let you write `const name = input || "anonymous"` and `user && user.name`. There is a sharper tool for "only when null or undefined" — the `??` operator — which the next lessons in this module cover.

When you genuinely need a real `boolean` out of any value, coerce it with `Boolean(x)` or the double-bang `!!x`:

```console runnable
$ node -e 'console.log(Boolean("text"), !!"", !!"0")'
true false true
```

## Strict equality, not loose

Use `===` (strict), not `==` (loose). Loose `==` coerces its operands before comparing, which produces results no one wants:

```console runnable
$ node -e 'console.log(0 == ""); console.log(0 === "")'
true
false
```

`0 == ""` is `true` because `==` coerces both sides, treating the empty string as `0`. `0 === ""` is `false`, which is the sane answer: a number is not a string. Always reach for `===` and `!==`; loose equality has no use that strict cannot do more clearly.

```mistakes
- **Testing an array with `if (array)`.** Every array is truthy, empty or not. Use `if (array.length)` to ask whether it has elements.
- **Assuming `\"0\"` or `\"false\"` is falsy.** Only the empty string is falsy. Any non-empty string is truthy — parse text to a number or boolean before testing it.
- **Expecting `&&`/`||` to return `true`/`false`.** They return an operand. `0 || 42` is `42`, not `true`. That is a feature, but know it.
- **Using `==` instead of `===`.** Loose equality coerces and surprises (`0 == \"\"` is `true`). Use strict `===`/`!==` everywhere.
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
  - 'Remember only the empty string is falsy; `"0"` is truthy.'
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
  Still in `~/lab/values-and-primitive-types/booleans`, write `default.ts` with a function `displayName(input: string)` that returns `input` when it is a non-empty string, and the string `"anonymous"` when `input` is empty — using the `||` fallback pattern in one line.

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
