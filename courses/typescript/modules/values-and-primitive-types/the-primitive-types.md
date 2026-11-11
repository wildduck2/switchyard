---
id: the-primitive-types
title: The primitive types
summary: "Everything in a TypeScript program is built from a small set of primitive types — string, number, boolean, bigint, symbol, null and undefined. A primitive is a plain, immutable value, not an object. This lesson names all seven, writes a literal of each, and shows you two ways to ask what type a value has: the runtime `typeof` operator, and the type the compiler infers, which for a `const` is surprisingly specific."
minutes: 25
objectives:
  - Name the seven primitive types of JavaScript and TypeScript
  - Write a literal value of each primitive
  - Use the runtime `typeof` operator and know its one famous quirk
  - Read the type the compiler infers for a literal
  - Use the lowercase type names, not the capitalized wrapper objects
sources:
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
  - title: "MDN: Primitive"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Primitive
  - title: "MDN: typeof operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/typeof
resources:
  - title: "MDN: JavaScript data types"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Data_structures
    kind: docs
    note: "The runtime side of the story — what a primitive is, how it differs from an object, and why `typeof null` is `object`. The types in this lesson are TypeScript's names for these values."
  - title: "TypeScript Handbook: The primitives"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#the-primitives-string-number-and-boolean
    kind: docs
    note: "The three you will use most, with the rule that matters: use lowercase `string`/`number`/`boolean`, never the capitalized wrapper types."
---

## Seven kinds of value

Every value in JavaScript is either an **object** or a **primitive**. A primitive is a single, immutable value with no properties of its own to change — the number `42`, the string `"duck"`, the boolean `true`. There are exactly seven primitive types, and TypeScript has a name for each:

| Type | A literal | What it holds |
|------|-----------|---------------|
| `string` | `"duck"` | text |
| `number` | `42`, `3.14` | any number, whole or fractional |
| `boolean` | `true`, `false` | a yes/no value |
| `bigint` | `10n` | whole numbers past the safe limit |
| `symbol` | `Symbol("id")` | a guaranteed-unique marker |
| `null` | `null` | a deliberate "no value" |
| `undefined` | `undefined` | a value that was never set |

You will spend almost all your time with the first three. `bigint` and `symbol` have specific jobs — `bigint` is the next lesson, and `symbol` gets its own module, [[symbols-and-well-known-symbols]]. `null` and `undefined` are the two kinds of "nothing," and they get their own lesson later in this module.

## Asking a value its type at runtime

JavaScript has a `typeof` operator that, at runtime, hands back a string naming the kind of value. Run it on one of each:

```console runnable
$ mkdir -p ~/lab/values-and-primitive-types

$ cd ~/lab/values-and-primitive-types

$ cat > kinds.ts <<'EOF'
console.log(typeof "duck")
console.log(typeof 42)
console.log(typeof true)
console.log(typeof 10n)
console.log(typeof Symbol("id"))
console.log(typeof undefined)
console.log(typeof null)
EOF

$ node kinds.ts
string
number
boolean
bigint
symbol
undefined
object
```

Six of the seven report exactly what you expect. The last one does not: **`typeof null` is `"object"`, not `"null"`.** This is a famous, decades-old bug in JavaScript that can never be fixed without breaking the web, so it is simply a fact to memorize. `null` is a primitive; `typeof` just mislabels it. Every other primitive names itself.

```quiz
id: prim-typeof-null
question: "What does `typeof null` evaluate to?"
options:
  - "`\"null\"`"
  - text: "`\"object\"` — a long-standing JavaScript quirk"
    correct: true
  - "`\"undefined\"`"
  - It throws an error
explain: "`typeof null` is `\"object\"`, a bug baked into JavaScript since the beginning and kept for backward compatibility. `null` is still a primitive; `typeof` simply reports it wrong. Every other primitive reports its own name."
```

## The type the compiler gives a literal

`typeof` is a runtime operator. The compiler has its own, deeper answer to "what type is this?" — and for a `const`, it is more specific than you might guess. Emit a declaration file and read what the compiler inferred:

```console runnable
$ cat > lits.ts <<'EOF'
const s = "hello"
const n = 42
const b = true
const big = 10n
EOF

$ tsc --declaration --emitDeclarationOnly lits.ts

$ cat lits.d.ts
declare const s = "hello";
declare const n = 42;
declare const b = true;
declare const big = 10n;
```

Look closely: the compiler did not say `s` is `string`. It said `s` is `"hello"` — the exact value. Because `const s` can never be reassigned, the compiler knows `s` will *always* be `"hello"`, so it gives it the narrowest possible type: the **literal type** `"hello"`. Same for `n` (`42`), `b` (`true`), and `big` (`10n`). A `const` holding a primitive gets a literal type; a `let`, which can change, gets the wide type like `string`. That difference is the whole of this module's last lesson, and literal types open up in [[unions-and-literals]]. For now, just notice the compiler knows more than "it's a string."

## Lowercase types, not the wrappers

JavaScript also has capitalized globals `String`, `Number`, and `Boolean`. These are **wrapper objects**, not the primitive types, and you should almost never write them in an annotation. The type you want is the lowercase one:

```console runnable
$ cat > casing.ts <<'EOF'
const good: string = "duck"
const bad: String = "duck"
EOF

$ tsc --noEmit casing.ts

$ echo "exit $?"
exit 0
```

Both type-check here, but `String` (capital S) means "an object created by `new String()`," which is a different, clumsier thing than the primitive `string`. The lowercase `string`, `number`, and `boolean` are the primitive types and the only ones you should use. A capitalized annotation is a beginner tell that causes real friction later, so train your fingers to lowercase now.

```quiz
id: prim-lowercase
question: Which is the correct type annotation for a primitive text value?
options:
  - text: "`const name: string`"
    correct: true
  - "`const name: String`"
  - "`const name: Text`"
  - "`const name: str`"
explain: "The primitive type is lowercase `string`. Capital `String` is the wrapper-object type, which you should not use in annotations. There is no `Text` or `str` type in TypeScript."
```

```quiz
id: prim-count
question: How many primitive types do JavaScript and TypeScript have?
options:
  - Three
  - Five
  - text: Seven — string, number, boolean, bigint, symbol, null, and undefined
    correct: true
  - Unlimited
explain: "There are seven: string, number, boolean, bigint, symbol, null, and undefined. Everything that is not one of these — arrays, functions, plain objects — is an object."
```

```mistakes
- **Expecting `typeof null` to be `\"null\"`.** It is `\"object\"`, a permanent JavaScript quirk. Checking for null needs `value === null`, not `typeof`.
- **Writing capitalized `String`, `Number`, `Boolean` in annotations.** Those are wrapper-object types. Use lowercase `string`, `number`, `boolean`.
- **Thinking a `const` string is typed `string`.** A `const` holding a literal gets the literal type (`\"hello\"`), not the wide type. A `let` gets the wide type. The next lessons build on this.
- **Treating `null` and `undefined` as the same thing.** They are two distinct primitives with different meanings, covered later in this module.
```

## Practice

```task
id: prim-identify
title: Report the kind of each value
goal: |
  Work in `~/lab/values-and-primitive-types`. Write `report.ts` that declares one value of each of these four primitives — a string, a number, a boolean, and a bigint — and prints the `typeof` of each, one per line, in that order.

  The output must be exactly:

  ```
  string
  number
  boolean
  bigint
  ```
setup: |
  mkdir -p /home/learner/lab/values-and-primitive-types
hints:
  - 'A bigint literal ends in `n`, like `100n`.'
  - 'Print each with `console.log(typeof theValue)`.'
  - 'Order matters: string, number, boolean, bigint.'
checks:
  - name: The typeof of each primitive prints in order
    run: cd /home/learner/lab/values-and-primitive-types && node report.ts
    expect: |
      string
      number
      boolean
      bigint
solution: |
  cd ~/lab/values-and-primitive-types
  cat > report.ts <<'EOF'
  const text = "duck"
  const amount = 42
  const ready = true
  const huge = 100n

  console.log(typeof text)
  console.log(typeof amount)
  console.log(typeof ready)
  console.log(typeof huge)
  EOF
  node report.ts
```

```task
id: prim-literal-type
title: Catch a literal type in the declaration
goal: |
  Still in `~/lab/values-and-primitive-types`, write `pick.ts` with a single `const` named `color` assigned the string `"green"`, with NO type annotation.

  Emit a declaration file and confirm the compiler inferred the literal type `"green"` — not the wide type `string`.
setup: |
  mkdir -p /home/learner/lab/values-and-primitive-types
hints:
  - 'Leave the type off: `const color = "green"`.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly pick.ts`.'
  - 'Read `pick.d.ts`; it should say `color = "green"`, not `color: string`.'
checks:
  - name: The declaration shows the literal type, not the wide type
    run: cd /home/learner/lab/values-and-primitive-types && tsc --declaration --emitDeclarationOnly pick.ts && grep -q 'color = "green"' pick.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/values-and-primitive-types
  cat > pick.ts <<'EOF'
  const color = "green"
  EOF
  tsc --declaration --emitDeclarationOnly pick.ts
  cat pick.d.ts
```
