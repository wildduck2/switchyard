---
id: intrinsic-string-helpers
title: "Intrinsic string helpers"
summary: "TypeScript ships four built-in types that transform a string literal's case at the type level: `Uppercase`, `Lowercase`, `Capitalize` and `Uncapitalize`. They are *intrinsic* — implemented inside the compiler, not written in TypeScript — and they take a string literal type and return the transformed one, so `Capitalize<\"click\">` is the type `\"onClick\"` once you prefix it. This lesson applies all four, reads the exact literal each produces, and keeps them straight from their runtime cousins like `.toUpperCase()`, which do the same job to values rather than types."
minutes: 22
objectives:
  - "Transform a literal's case with `Uppercase`, `Lowercase`, `Capitalize` and `Uncapitalize`"
  - "Read the exact literal type each helper produces"
  - "Combine a case helper with a template literal, as in `` `on${Capitalize<K>}` ``"
  - "Distinguish the type-level helpers from the runtime string methods"
  - "Know the helpers are intrinsic and cannot be written in TypeScript"
sources:
  - title: "TypeScript Handbook: Intrinsic String Manipulation Types"
    url: https://www.typescriptlang.org/docs/handbook/2/template-literal-types.html#intrinsic-string-manipulation-types
  - title: "MDN: String.prototype.toUpperCase"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String/toUpperCase
resources:
  - title: "TypeScript 4.1 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-1.html
    kind: reference
    note: "The release that added the four intrinsic helpers alongside template literal types. It explains that `Uppercase` and friends are compiler built-ins with no TypeScript source you can inspect."
  - title: "MDN: String"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String
    kind: docs
    note: "The runtime String object, whose `toUpperCase`, `toLowerCase` and slicing methods are the value-level counterparts of these type-level helpers. The two never meet: one transforms types, the other transforms values."
---

## Four built-in case transforms

A template literal type can hold a placeholder, but sometimes you need to *change* the text in a slot, not just insert it. TypeScript gives you four intrinsic types for the most common change — case — and each takes a string literal type and returns a new one.

Reveal all four at once by assigning a number to each, so the error prints the transformed literal:

```console runnable
$ cd ~/lab/template-literal-types

$ cat > helpers.ts <<'EOF'
const up: Uppercase<"hello"> = 1
const down: Lowercase<"HELLO"> = 1
const cap: Capitalize<"hello world"> = 1
const uncap: Uncapitalize<"Hello"> = 1
EOF

$ tsc --noEmit helpers.ts
helpers.ts(1,7): error TS2322: Type '1' is not assignable to type '"HELLO"'.
helpers.ts(2,7): error TS2322: Type '1' is not assignable to type '"hello"'.
helpers.ts(3,7): error TS2322: Type '1' is not assignable to type '"Hello world"'.
helpers.ts(4,7): error TS2322: Type '1' is not assignable to type '"hello"'.
```

Read each result straight off the error. `Uppercase<"hello">` is `"HELLO"`. `Lowercase<"HELLO">` is `"hello"`. `Capitalize<"hello world">` is `"Hello world"` — note it upper-cases only the first character, leaving the rest alone. `Uncapitalize<"Hello">` is `"hello"` — the mirror image, lower-casing only the first character. Each one is a type, and its value is a single, exact literal.

```quiz
id: tlt-helpers-which
question: "What type is `Capitalize<\"hello world\">`?"
options:
  - text: "`\"Hello world\"` — only the first character is upper-cased"
    correct: true
  - "`\"HELLO WORLD\"` — the whole string is upper-cased"
  - "`\"Hello World\"` — every word is capitalized"
  - "`string` — the helper widens the literal"
explain: "`Capitalize` upper-cases the first character only and leaves the rest untouched, so `\"hello world\"` becomes `\"Hello world\"`. Upper-casing the whole string is `Uppercase`; there is no built-in that capitalizes every word."
```

## Combining a helper with a template

The helpers earn their keep inside a template literal type, where they reshape a placeholder before it is joined. The classic case is turning an event name into its handler name — `click` into `onClick` — by capitalizing and prefixing:

```console runnable
$ cat > handler.ts <<'EOF'
type HandlerName = `on${Capitalize<"click">}`
const h: HandlerName = "x"
EOF

$ tsc --noEmit handler.ts
handler.ts(2,7): error TS2322: Type '"x"' is not assignable to type '"onClick"'.
```

`Capitalize<"click">` became `"Click"`, the literal `on` prefixed it, and the whole type is `"onClick"`. In the next lessons the placeholder will be a union or a key rather than a fixed `"click"`, and the helper will transform every member — but the mechanism is exactly this.

## The helpers are types, not functions

These four are not the runtime string methods wearing a type hat. `Uppercase` exists only in the type system; it has no runtime form, and you cannot call it. Transforming an actual string value at runtime is a different tool — `String.prototype.toUpperCase` and friends:

```console runnable
$ cat > runtime.ts <<'EOF'
const label = "hello"
const shout = label.toUpperCase()
console.log(shout)
EOF

$ node runtime.ts
HELLO
```

`toUpperCase()` is a method on the string value `label`; it runs when the program runs and returns a new string. `Uppercase<T>` is a type operator the compiler evaluates and then erases — nothing of it survives to runtime. They share a purpose, upper-casing, at two different layers, and confusing them is the main trap here: you cannot write `Uppercase("hello")` to transform a value, and you cannot write `"hello".toUpperCase()` in a type.

A second thing to know: the four helpers are **intrinsic**. Unlike `Partial` or `ReturnType`, which are ordinary TypeScript definitions you can open and read, these are implemented in the compiler itself. There is no `.ts` source to inspect, because string-case transformation cannot be expressed in the type system's own rules — the compiler just does it.

```quiz
id: tlt-helpers-runtime
question: "How do you upper-case a string *value* at runtime?"
options:
  - text: "`value.toUpperCase()` — a runtime String method"
    correct: true
  - "`Uppercase(value)` — call the intrinsic helper"
  - "`Uppercase<typeof value>` — it transforms the value too"
  - "You cannot upper-case a value, only a type"
explain: "`Uppercase<T>` is a type-level operator with no runtime existence. To transform a value you call the String method `toUpperCase()`. The two live on different layers and never substitute for each other."
```

```mistakes
- **Calling an intrinsic helper like a function.** `Uppercase("hi")` is not valid code; `Uppercase<"hi">` is a type. To transform a value, use `.toUpperCase()`.
- **Expecting `Capitalize` to title-case every word.** It upper-cases the first character only. `"hello world"` becomes `"Hello world"`, not `"Hello World"`.
- **Looking for the helpers' source.** They are intrinsic — built into the compiler, with no TypeScript definition to read. `Partial` and `Pick` have source; these four do not.
- **Passing a non-literal to a helper.** `Uppercase<string>` is just `Uppercase<string>` / `string`-shaped, not a useful literal. The helpers pay off on literal types and unions of them.
```

## Practice

```task
id: tlt-getter-name
title: Build a getter name with Capitalize
goal: |
  Work in `~/lab/template-literal-types`. Write `getter.ts` with a type `type GetterName = ` `` `get${Capitalize<"name">}` `` `` and a line `const probe: GetterName = "wrong"` to reveal it.

  Run `tsc --noEmit getter.ts` and confirm the error shows the computed type is `"getName"`.
setup: |
  mkdir -p /home/learner/lab/template-literal-types
hints:
  - 'Prefix the literal `get` to `Capitalize<"name">`.'
  - '`Capitalize<"name">` is `"Name"`, so the whole type is `"getName"`.'
  - 'Assign a non-matching string to force the literal into the error.'
checks:
  - name: The computed name is getName
    run: cd /home/learner/lab/template-literal-types && tsc --noEmit getter.ts 2>&1 | grep -q "'\"getName\"'" && echo ok
    expect: ok
solution: |
  cd ~/lab/template-literal-types
  cat > getter.ts <<'EOF'
  type GetterName = `get${Capitalize<"name">}`
  const probe: GetterName = "wrong"
  EOF
  tsc --noEmit getter.ts
```

```task
id: tlt-screaming
title: Upper-case a whole key
goal: |
  Still in `~/lab/template-literal-types`, write `scream.ts` with `type EnvVar = Uppercase<"database_url">` and reveal it with `const probe: EnvVar = 0`.

  Run `tsc --noEmit scream.ts` and confirm the computed type is `"DATABASE_URL"`.
setup: |
  mkdir -p /home/learner/lab/template-literal-types
hints:
  - '`Uppercase` upper-cases every character, not just the first.'
  - 'Assign a number so the error prints the string literal type.'
  - 'The result keeps the underscore; only the letters change case.'
checks:
  - name: The computed type is the all-caps literal
    run: cd /home/learner/lab/template-literal-types && tsc --noEmit scream.ts 2>&1 | grep -q 'DATABASE_URL' && echo ok
    expect: ok
solution: |
  cd ~/lab/template-literal-types
  cat > scream.ts <<'EOF'
  type EnvVar = Uppercase<"database_url">
  const probe: EnvVar = 0
  EOF
  tsc --noEmit scream.ts
```
