---
id: parse-dont-validate
title: "Parse, don't validate"
summary: "A validating function checks a value and returns a boolean, which throws the knowledge away the instant it returns — the caller still holds the loose type and can forget to check again; a parsing function checks the value and returns it at a narrower type, so the proof is captured in the type and cannot be lost. This lesson builds both shapes against the same data, watches the compiler reject code that skipped the parse step, and settles on the rule every validator in this module follows: take `unknown`, return a precise type or throw, and do it once at the edge."
minutes: 22
objectives:
  - "State the difference between validating (returns a boolean) and parsing (returns a narrower type)"
  - "See how a boolean check leaves the caller holding the same loose type"
  - "Write a parser that takes `unknown` and returns a precise type or throws"
  - "Use a type the compiler only lets you obtain by parsing, so the check cannot be skipped"
  - "Adopt the parse-at-the-edge rule as the module's guiding principle"
sources:
  - title: "Parse, don't validate (Alexis King)"
    url: https://lexi-lambda.github.io/blog/2019/11/05/parse-don-t-validate/
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
  - title: "TypeScript Handbook: type predicates"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#using-type-predicates
resources:
  - title: "TypeScript Handbook: assertion functions"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-7.html#assertion-functions
    kind: reference
    note: "The reference for `asserts x is T` functions, the other shape a parser can take: it narrows in place and throws on failure. Reach for it when you want to validate and keep using the same variable."
  - title: "TypeScript Handbook: everyday types (tuples)"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#tuple-types
    kind: reference
    note: "How tuple types like `[T, ...T[]]` are written and read. The non-empty-array example in this lesson is a tuple type used as a parse result."
---

## Two shapes for the same check

Say you have a `string[]` and you need its first element. The array might be empty, so you have to check. There are two ways to write that check, and they look almost the same but behave very differently downstream.

The first is **validation**: a function that answers a yes/no question.

```ts
function isNonEmpty(arr: string[]): boolean {
  return arr.length > 0
}
```

It returns a `boolean`. That boolean is true knowledge at the moment it is produced — but it is attached to nothing. The caller learns "yes, non-empty", uses it in an `if`, and the instant the function returns, the type of `arr` is still `string[]`. Nothing about the array's type records that you checked. A second function, further along, gets the array and has to check all over again — or forgets to, and reads `arr[0]` on an empty array.

The second is **parsing**: a function that returns the value at a type that is only reachable by passing the check.

```ts
type NonEmptyArray<T> = [T, ...T[]]

function parseNonEmpty<T>(arr: T[]): NonEmptyArray<T> {
  if (arr.length === 0) throw new Error("expected a non-empty array")
  return arr as NonEmptyArray<T>
}
```

`NonEmptyArray<T>` is a tuple type: at least one `T`, then zero or more. A value of that type is guaranteed to have an element at index `0`. `parseNonEmpty` is the only way to get one from an ordinary array — it checks, and on success hands back the **same array at a better type**. The knowledge "this is non-empty" now lives in the type, where it cannot leak out.

## The compiler enforces the parse step

Here is why that matters. Write a function that only accepts the parsed type, and then try to call it without parsing:

```console runnable
$ mkdir -p ~/lab/runtime-validation/parse

$ cd ~/lab/runtime-validation/parse

$ cat > parse-error.ts <<'EOF'
type NonEmptyArray<T> = [T, ...T[]]

function parseNonEmpty<T>(arr: T[]): NonEmptyArray<T> {
  if (arr.length === 0) throw new Error("expected a non-empty array")
  return arr as NonEmptyArray<T>
}

function head<T>(arr: NonEmptyArray<T>): T {
  return arr[0]
}

const names: string[] = JSON.parse('["ada","grace"]')
console.log(head(names))
EOF
```

`head` takes a `NonEmptyArray<T>` and reads index `0` with no check, because its type promises an element is there. The last line passes `names`, a plain `string[]`, straight to it:

```console
$ tsc --noEmit parse-error.ts
parse-error.ts(13,18): error TS2345: Argument of type 'string[]' is not assignable to parameter of type 'NonEmptyArray<string>'.
  Source provides no match for required element at position 0 in target.
```

The compiler refuses. A `string[]` might be empty, so it is not a `NonEmptyArray<string>`, so you may not call `head` with it. The only way to get the code to compile is to route the array through `parseNonEmpty` first. The check is no longer something a caller can forget — the type system will not let the program build until the parse has happened.

Fix it by parsing, and `head` becomes safe:

```console runnable
$ cat > parse-ok.ts <<'EOF'
type NonEmptyArray<T> = [T, ...T[]]

function parseNonEmpty<T>(arr: T[]): NonEmptyArray<T> {
  if (arr.length === 0) throw new Error("expected a non-empty array")
  return arr as NonEmptyArray<T>
}

function head<T>(arr: NonEmptyArray<T>): T {
  return arr[0]
}

const names: string[] = JSON.parse('["ada","grace"]')
const checked = parseNonEmpty(names)
console.log(head(checked))

const empty: string[] = JSON.parse("[]")
console.log(head(parseNonEmpty(empty)))
EOF
```

```console
$ tsx parse-ok.ts
ada
/home/learner/lab/runtime-validation/parse/parse-ok.ts:4
  if (arr.length === 0) throw new Error("expected a non-empty array")
                              ^

Error: expected a non-empty array
    at parseNonEmpty (/home/learner/lab/runtime-validation/parse/parse-ok.ts:4:31)
    …
```

The good array prints `ada`. The empty one does not reach `head` at all — `parseNonEmpty` throws first, at the boundary, with a message that says exactly what was wrong. That is the shape you want: bad data stops at the gate, and everything past the gate is trustworthy.

## The rule for the rest of this module

A parser has one signature, and you will see it everywhere from here on:

```ts
function parse(input: unknown): T   // returns a T, or throws
```

It takes `unknown` — the honest type for data you have not checked, from the last lesson — and returns a precise `T`, or throws if the input cannot be one. Run it **once**, at the edge where the data enters, and hand the clean `T` to the rest of the program. Everything inside the boundary then works with real types and never re-checks.

The alternative spelling is an **assertion function**, `function assert(input: unknown): asserts input is T`, which narrows the variable in place and throws on failure instead of returning a new value. It is the same idea — check once, capture the result in the type — and the handbook link above has the details. Either way, the principle is the title: parse, don't validate. Turn the check into a type, not a boolean, so the knowledge survives.

The next lesson stops hand-writing these parsers one field at a time and reaches for a schema library that generates them, with the static type thrown in.

```quiz
id: pdv-boolean-loses
question: "Why does a validating function that returns `boolean` fail to help code further downstream?"
options:
  - text: "The boolean is not attached to the value's type, so after the function returns the caller still holds the original loose type and must check again"
    correct: true
  - "Booleans are slower to check than types at runtime"
  - "A boolean return cannot be used inside an `if` statement"
  - "The compiler forbids returning `boolean` from validation functions"
explain: "`isNonEmpty(arr): boolean` tells you something true, but the array's type stays `string[]`. The knowledge evaporates on return. A parser returns the value at a narrower type, so the proof lives in the type and travels with the value."
```

```quiz
id: pdv-parser-signature
question: "What is the signature of a parser in the parse-don't-validate style?"
options:
  - text: "It takes `unknown` and returns a precise type `T`, or throws when the input cannot be a `T`"
    correct: true
  - "It takes a `T` and returns a `boolean` saying whether `T` is valid"
  - "It takes `any` and returns `any`, leaving checking to the caller"
  - "It takes `unknown` and always returns `unknown`"
explain: "`parse(input: unknown): T` is the shape: accept the honest unchecked type, and either hand back a trustworthy `T` or throw at the boundary. The result's type records that the check passed."
```

```mistakes
- **Returning a boolean when you could return a type.** A `boolean` check has to be remembered and repeated. A parser that returns the narrowed value makes the compiler carry the proof for you, so later code cannot skip it.
- **Parsing deep inside the program instead of at the edge.** If every function re-checks the same data, the data's type is loose everywhere and the checks multiply. Parse once, at the boundary, and let clean types flow inward.
- **Using a cast instead of a check.** `arr as NonEmptyArray<T>` with no `if` in front of it is a lie, not a parse. The cast is only sound because `parseNonEmpty` threw first when the array was empty. A cast with no runtime check behind it is exactly the `any`-style trust the last lesson warned against.
- **Letting a parser return a value on failure.** A parser either returns a valid `T` or throws (or, in the `safeParse` style of the next lesson, returns a tagged failure). Returning a default silently can hide bad data that you needed to know about.
```

```task
id: pdv-parse-port
title: Parse a port, don't validate it
goal: |
  Work in `~/lab/runtime-validation/port`. Create `port.ts` exporting `parsePort(raw: unknown): number`. It must accept only a string that is a positive integer: on success return the number; on anything else throw `new Error("invalid port")`. Reject `"0"`, negative numbers, non-integers like `"80.5"`, non-numeric strings, and non-string inputs.

  A probe will import `parsePort`, call it with `"8080"`, and print the result; and call it with `"0"` inside a `try`/`catch` and print `rejected` on failure.
setup: |
  mkdir -p /home/learner/lab/runtime-validation/port
hints:
  - "Guard the type first: `if (typeof raw !== \"string\") throw ...`."
  - "`Number(raw)` turns the string into a number (or `NaN`); check `Number.isInteger(n)` and `n > 0`."
  - "`Number(\"80.5\")` is `80.5`, which `Number.isInteger` rejects — good."
checks:
  - name: a valid port string parses to the number
    run: 'cd /home/learner/lab/runtime-validation/port && printf ''import { parsePort } from "./port.ts"\nconsole.log(parsePort("8080"))\n'' > _probe.ts && tsx _probe.ts'
    expect: "8080"
  - name: an invalid port throws
    run: 'cd /home/learner/lab/runtime-validation/port && printf ''import { parsePort } from "./port.ts"\ntry { parsePort("0") } catch { console.log("rejected") }\n'' > _probe2.ts && tsx _probe2.ts'
    expect: rejected
solution: |
  cd ~/lab/runtime-validation/port
  cat > port.ts <<'EOF'
  export function parsePort(raw: unknown): number {
    if (typeof raw !== "string") throw new Error("invalid port")
    const n = Number(raw)
    if (!Number.isInteger(n) || n <= 0) throw new Error("invalid port")
    return n
  }
  EOF
  printf 'import { parsePort } from "./port.ts"\nconsole.log(parsePort("8080"))\n' > _probe.ts
  tsx _probe.ts
```

```task
id: pdv-parsed-type
title: A type you can only reach by parsing
goal: |
  Work in `~/lab/runtime-validation/email`. Create `email.ts` that defines a branded type `type Email = string & { readonly __brand: "Email" }`, exports `parseEmail(raw: unknown): Email` (throw `new Error("invalid email")` unless `raw` is a string containing an `@`), and exports `send(to: Email): string` that returns `` `sent to ${to}` ``.

  Because `send` only accepts `Email`, calling it with a plain string must be a **compile** error. A probe will parse `"ada@example.com"` and pass the result to `send`, printing `sent to ada@example.com`.
setup: |
  mkdir -p /home/learner/lab/runtime-validation/email
hints:
  - "The brand is a compile-time tag: `string & { readonly __brand: \"Email\" }`. No such property exists at runtime."
  - "In `parseEmail`, after checking, return `raw as Email` — the cast is sound because you checked first."
  - "`send` must take `Email`, not `string`, so that an unparsed string is rejected by the compiler."
checks:
  - name: parse-then-send prints the address
    run: 'cd /home/learner/lab/runtime-validation/email && printf ''import { parseEmail, send } from "./email.ts"\nconsole.log(send(parseEmail("ada@example.com")))\n'' > _probe.ts && tsx _probe.ts'
    expect: sent to ada@example.com
  - name: passing a raw string to send is a compile error
    run: 'cd /home/learner/lab/runtime-validation/email && printf ''import { send } from "./email.ts"\nconsole.log(send("ada@example.com"))\n'' > _bad.ts; tsc --noEmit --allowImportingTsExtensions _bad.ts >/dev/null 2>&1 && echo compiled || echo rejected'
    expect: rejected
solution: |
  cd ~/lab/runtime-validation/email
  cat > email.ts <<'EOF'
  type Email = string & { readonly __brand: "Email" }

  export function parseEmail(raw: unknown): Email {
    if (typeof raw !== "string" || !raw.includes("@")) {
      throw new Error("invalid email")
    }
    return raw as Email
  }

  export function send(to: Email): string {
    return `sent to ${to}`
  }
  EOF
  printf 'import { parseEmail, send } from "./email.ts"\nconsole.log(send(parseEmail("ada@example.com")))\n' > _probe.ts
  tsx _probe.ts
```
