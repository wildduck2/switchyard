---
id: intrinsic-string-helpers
title: "Intrinsic string helpers"
summary: "TypeScript has four built-in types that change the case of a string literal type: `Uppercase`, `Lowercase`, `Capitalize` and `Uncapitalize`. They are intrinsic, which means the compiler implements them directly. Each takes a string literal type and returns the transformed one, so `Capitalize<\"click\">` is `\"Click\"`, and `` `on${Capitalize<\"click\">}` `` is `\"onClick\"`. This lesson applies all four, reads the exact literal each one produces and separates them from runtime methods such as `.toUpperCase()`, which do the same job to values instead of types."
minutes: 22
objectives:
  - "Transform a literal's case with `Uppercase`, `Lowercase`, `Capitalize` and `Uncapitalize`"
  - "Read the exact literal type each helper produces"
  - "Combine a case helper with a template literal, as in `` `on${Capitalize<K>}` ``"
  - "Distinguish the type-level helpers from the runtime string methods"
  - "Know that the helpers are intrinsic and built into the compiler"
sources:
  - title: "TypeScript Handbook: Intrinsic String Manipulation Types"
    url: https://www.typescriptlang.org/docs/handbook/2/template-literal-types.html#intrinsic-string-manipulation-types
  - title: "MDN: String.prototype.toUpperCase"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String/toUpperCase
resources:
  - title: "TypeScript 4.1 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-1.html
    kind: reference
    note: "The release that added the four case helpers together with template literal types, with an example of each."
  - title: "MDN: String"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String
    kind: docs
    note: "The runtime String object. Its `toUpperCase` and `toLowerCase` methods do to values what these helpers do to types."
---

## Four built-in case transforms

A template literal type can hold a placeholder, but sometimes you need to change the text in a slot, not only insert it. TypeScript has four intrinsic types for the most common change, the case of the letters. Each one takes a string literal type and returns a new one.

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

Read each result from the error. `Uppercase<"hello">` is `"HELLO"`. `Lowercase<"HELLO">` is `"hello"`. `Capitalize<"hello world">` is `"Hello world"`, because it upper-cases only the first character and leaves the rest alone. `Uncapitalize<"Hello">` is `"hello"`, because it does the opposite and lower-cases only the first character. Each result is a single literal type.

```quiz
id: tlt-helpers-which
question: "What type is `Capitalize<\"hello world\">`?"
options:
  - text: "`\"Hello world\"`, because only the first character is upper-cased"
    correct: true
  - "`\"HELLO WORLD\"`, because the whole string is upper-cased"
  - "`\"Hello World\"`, because every word is capitalized"
  - "`string`, because the helper widens the literal"
explain: "`Capitalize` upper-cases only the first character and leaves the rest unchanged, so `\"hello world\"` becomes `\"Hello world\"`. `Uppercase` upper-cases the whole string, and no built-in type capitalizes every word."
```

## Combining a helper with a template

The helpers are most useful inside a template literal type, where they change a placeholder before it is joined. A common case turns an event name into its handler name, such as `click` into `onClick`, by capitalizing it and adding a prefix:

```console runnable
$ cat > handler.ts <<'EOF'
type HandlerName = `on${Capitalize<"click">}`
const h: HandlerName = "x"
EOF

$ tsc --noEmit handler.ts
handler.ts(2,7): error TS2322: Type '"x"' is not assignable to type '"onClick"'.
```

`Capitalize<"click">` became `"Click"`, the literal `on` went in front of it, and the whole type is `"onClick"`. In the next lessons the placeholder is a union or a key instead of a fixed `"click"`, and the helper transforms every member, but the mechanism is the same.

## The helpers are types, not functions

These four are not the runtime string methods. `Uppercase` exists only in the type system. It has no runtime form, and you cannot call it. To transform a string value at runtime, you use a different tool, a method such as `String.prototype.toUpperCase`:

```console runnable
$ cat > runtime.ts <<'EOF'
const label = "hello"
const shout = label.toUpperCase()
console.log(shout)
EOF

$ node runtime.ts
HELLO
```

`toUpperCase()` is a method on the string value `label`. It runs when the program runs and returns a new string. `Uppercase<T>` is a type operator that the compiler evaluates and then erases, so nothing of it is left at runtime. The two do the same job at two different layers, and mixing them up is the main trap here. You cannot write `Uppercase("hello")` to transform a value, and you cannot write `"hello".toUpperCase()` in a type.

The four helpers are also *intrinsic*. `Partial` and `ReturnType` are ordinary TypeScript definitions that you can open and read, but these four are implemented in the compiler itself. Their declarations in the standard library have the keyword `intrinsic` where a definition would go, as in `type Uppercase<S extends string> = intrinsic`, and the compiler does the work directly.

```quiz
id: tlt-helpers-runtime
question: "How do you upper-case a string value at runtime?"
options:
  - text: "`value.toUpperCase()`, a runtime String method"
    correct: true
  - "`Uppercase(value)`, a call to the intrinsic helper"
  - "`Uppercase<typeof value>`, because it transforms the value too"
  - "You cannot upper-case a value, only a type"
explain: "`Uppercase<T>` is a type operator that does not exist at runtime. To transform a value, you call the String method `toUpperCase()`. The two work at different layers, and neither can replace the other."
```

```mistakes
- **Calling an intrinsic helper like a function.** `Uppercase("hi")` fails with `TS2693`, because `Uppercase` is only a type. To transform a value, use `.toUpperCase()`.
- **Expecting `Capitalize` to title-case every word.** It upper-cases only the first character. `"hello world"` becomes `"Hello world"`, not `"Hello World"`.
- **Looking for the helpers' definitions.** They are intrinsic, so their declarations say only `intrinsic`. `Partial` and `Pick` have definitions that you can read, and these four do not.
- **Expecting `Uppercase<string>` to be `string`.** Given a non-literal, the helper stays a pattern: `Uppercase<string>` accepts `"ABC"` and rejects `"abc"`. The helpers give exact literals only for literal types and unions of them.
```

## Practice

```task
id: tlt-getter-name
title: Build a getter name with Capitalize
goal: |
  Work in `~/lab/template-literal-types`. Write `getter.ts` with a type `` type GetterName = `get${Capitalize<"name">}` `` and a line `const probe: GetterName = "wrong"` to reveal it.

  Run `tsc --noEmit getter.ts` and confirm that the error shows the computed type `"getName"`:

  ```
  getter.ts(2,7): error TS2322: Type '"wrong"' is not assignable to type '"getName"'.
  ```
setup: |
  mkdir -p /home/learner/lab/template-literal-types
hints:
  - 'Put the literal `get` in front of `Capitalize<"name">`.'
  - '`Capitalize<"name">` is `"Name"`, so the whole type is `"getName"`.'
  - 'Assign a string that does not match to force the literal into the error.'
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

  Run `tsc --noEmit scream.ts` and confirm that the computed type is `"DATABASE_URL"`:

  ```
  scream.ts(2,7): error TS2322: Type '0' is not assignable to type '"DATABASE_URL"'.
  ```
setup: |
  mkdir -p /home/learner/lab/template-literal-types
hints:
  - '`Uppercase` upper-cases every character, not only the first.'
  - 'Assign a number so the error prints the string literal type.'
  - 'The result keeps the underscore, and only the letters change case.'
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
