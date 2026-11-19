---
id: parse-dont-validate
title: "Parse, don't validate"
summary: "A validating function checks a value and returns a boolean, which throws the knowledge away the moment it returns, so the caller still holds the loose type and can forget to check again. A parsing function checks the value and returns it at a narrower type, so the proof is captured in the type and cannot be lost. This lesson builds both shapes against the same data and watches the compiler reject code that skipped the parse step. It then settles on the rule that every validator in this module follows. Take `unknown`, return a precise type or throw, and do it once at the edge."
minutes: 22
objectives:
  - "State the difference between validating, which returns a boolean, and parsing, which returns a narrower type"
  - "See how a boolean check leaves the caller holding the same loose type"
  - "Write a parser that takes `unknown` and returns a precise type or throws"
  - "Use a type that the compiler only lets you obtain by parsing, so the check cannot be skipped"
  - "Adopt parsing at the edge as the guiding principle of the module"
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
    note: "The reference for `asserts x is T` functions, the other shape that a parser can take, which narrows in place and throws on failure. Reach for it when you want to validate and keep using the same variable."
  - title: "TypeScript Handbook: everyday types (tuples)"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#tuple-types
    kind: reference
    note: "How tuple types such as `[T, ...T[]]` are written and read. The non-empty array in this lesson is a tuple type used as a parse result."
---

## Two shapes for the same check

Say you have a `string[]` and you need its first element. The array might be empty, so you have to check. There are two ways to write that check, and they look almost the same but behave very differently further along.

The first is *validation*, a function that answers a yes or no question.

```ts
function isNonEmpty(arr: string[]): boolean {
  return arr.length > 0
}
```

It returns a `boolean`. That boolean is true knowledge at the moment it is produced, but it is attached to nothing. The caller learns that the array is not empty and uses that in an `if`, and once the function returns, the type of `arr` is still `string[]`. Nothing in the type of the array records that you checked. A second function, further along, gets the array and has to check all over again, or forgets to and reads `arr[0]` on an empty array.

The second is *parsing*, a function that returns the value at a type that only passing the check can produce.

```ts
type NonEmptyArray<T> = [T, ...T[]]

function parseNonEmpty<T>(arr: T[]): NonEmptyArray<T> {
  if (arr.length === 0) throw new Error("expected a non-empty array")
  return arr as NonEmptyArray<T>
}
```

`NonEmptyArray<T>` is a tuple type, one `T` followed by zero or more. A value of that type is guaranteed to have an element at index `0`. `parseNonEmpty` is the only way to get one from an ordinary array. It checks, and on success it hands back the same array at a better type. The knowledge that the array is not empty now lives in the type, where it cannot leak out.

## The compiler enforces the parse step

This is why that matters. Write a function that accepts only the parsed type, then try to call it without parsing.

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

These commands print nothing. `head` takes a `NonEmptyArray<T>` and reads index `0` with no check, because its type promises that an element is there. The last line passes `names`, a plain `string[]`, straight to it.

```console
$ tsc --noEmit parse-error.ts
parse-error.ts(13,18): error TS2345: Argument of type 'string[]' is not assignable to parameter of type 'NonEmptyArray<string>'.
  Source provides no match for required element at position 0 in target.
```

`parse-error.ts(13,18)` points at `names` in the call on line 13. `TS2345` is the error for an argument of the wrong type, and the indented line under it gives the reason. The tuple type requires an element at position 0, and a `string[]` does not promise one. The run exits with `1`.

The compiler refuses, because a `string[]` might be empty, so it is not a `NonEmptyArray<string>`, and you may not call `head` with it. The only way to make the code compile is to route the array through `parseNonEmpty` first. The check is no longer something that a caller can forget, because the program will not build until the parse has happened.

Fix it by parsing, and `head` becomes safe.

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

`tsc --noEmit parse-ok.ts` prints nothing, so the file compiles. Run it.

```console
$ tsx parse-ok.ts
ada
/home/learner/lab/runtime-validation/parse/parse-ok.ts:4
  if (arr.length === 0) throw new Error("expected a non-empty array")
                              ^

Error: expected a non-empty array
    at parseNonEmpty (/home/learner/lab/runtime-validation/parse/parse-ok.ts:4:31)
    …

Node.js v24.22.2
$ echo $?
1
```

The good array prints `ada`. The empty one never reaches `head`, because `parseNonEmpty` throws first, at the boundary. Node points at the `throw` on line 4 and prints the message, which says exactly what was wrong. The first frame of the stack names `parseNonEmpty` as the function that threw, the rest of the trace is trimmed here, and the run exits with `1`. That is the shape that you want. Bad data stops at the gate, and everything past the gate is trustworthy.

## The rule for the rest of this module

A parser has one signature, and you will see it everywhere from here on.

```ts
function parse(input: unknown): T   // returns a T, or throws
```

It takes `unknown`, the honest type for unchecked data from the last lesson, and returns a precise `T`, or throws if the input cannot be one. Run it once, at the edge where the data enters, and hand the clean `T` to the rest of the program. Everything inside the boundary then works with real types and never checks again.

The other spelling is an *assertion function*, `function assert(input: unknown): asserts input is T`, which narrows the variable in place and throws on failure instead of returning a new value. It is the same idea, check once and capture the result in the type, and [[type-guards-and-assertions]] covers it in full. Either way, the principle is the title of this lesson. Turn the check into a type, not a boolean, so that the knowledge survives.

The next lesson stops writing these parsers by hand one field at a time and reaches for a schema library that generates them, with the static type thrown in.

```quiz
id: pdv-boolean-loses
question: "Why does a validating function that returns `boolean` fail to help the code further along?"
options:
  - text: "After it returns, the caller still holds the original loose type and must check again, because the boolean is not attached to the type of the value"
    correct: true
  - "The program runs slower, because a boolean takes longer to check than a type"
  - "The result cannot drive an `if` statement, because an `if` needs a type"
  - "The code does not compile, because the compiler forbids a `boolean` result from a check"
explain: "`isNonEmpty(arr): boolean` tells you something true, but the type of the array stays `string[]`, so the knowledge is gone once the function returns. A parser returns the value at a narrower type, so the proof lives in the type and travels with the value."
```

```quiz
id: pdv-parser-signature
question: "What is the signature of a parser in the parse, don't validate style?"
options:
  - text: "It takes `unknown` and returns a precise type `T` or throws, because the result type then records that the check passed"
    correct: true
  - "It takes a `T` and returns a `boolean`, because it only says whether the `T` is valid"
  - "It takes `any` and returns `any`, because checking is left to the caller"
  - "It takes `unknown` and always returns `unknown`, because a parser cannot know the shape"
explain: "`parse(input: unknown): T` is the shape. It accepts the honest unchecked type and either hands back a trustworthy `T` or throws at the boundary."
```

```mistakes
- **Returning a boolean when you could return a type.** A `boolean` check has to be remembered and repeated. A parser that returns the narrowed value makes the compiler carry the proof for you, so later code cannot skip it.
- **Parsing deep inside the program instead of at the edge.** If every function checks the same data again, the type of that data is loose everywhere, and the checks multiply. Parse once, at the boundary, and let clean types flow inward.
- **Using a cast instead of a check.** `arr as NonEmptyArray<T>` with no `if` in front of it is a lie, not a parse. The cast is only sound because `parseNonEmpty` threw first when the array was empty. A cast with no runtime check behind it is exactly the trust in `any` that the last lesson warned against.
- **Letting a parser return a value on failure.** A parser either returns a valid `T` or throws, or, in the `safeParse` style of the next lesson, returns a tagged failure. Returning a default quietly can hide bad data that you needed to know about.
- **Trusting `Number` to reject odd strings.** `Number("0x50")` is `80`, `Number("1e3")` is `1000` and `Number(" 443 ")` is `443`, so a check built on `Number` and `Number.isInteger` accepts all three. A port parser for real use would also refuse anything above `65535`, which is the highest port number.
```

```task
id: pdv-parse-port
title: Parse a port, don't validate it
goal: |
  Work in `~/lab/runtime-validation/port`. Create `port.ts` that exports `parsePort(raw: unknown): number`. It must accept only a string that holds a positive integer. On success, return the number, and on anything else, throw `new Error("invalid port")`. Reject `"0"`, negative numbers, numbers with a fraction such as `"80.5"`, strings that are not numbers and inputs that are not strings.

  One check imports `parsePort`, calls it with `"8080"`, and prints `8080`. The last calls it with `"0"` inside a `try` and `catch`, and must print exactly:

  ```
  rejected
  ```
setup: |
  mkdir -p /home/learner/lab/runtime-validation/port
hints:
  - "Guard the type first, with `if (typeof raw !== \"string\") throw ...`."
  - "`Number(raw)` turns the string into a number, or into `NaN`. Then check `Number.isInteger(n)` and `n > 0`."
  - "`Number(\"80.5\")` is `80.5`, which `Number.isInteger` rejects."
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
  Work in `~/lab/runtime-validation/email`. Create `email.ts` that defines a branded type, `type Email = string & { readonly __brand: "Email" }`, from [[branded-and-nominal-types]]. It also exports two functions.

  - `parseEmail(raw: unknown): Email`, which throws `new Error("invalid email")` unless `raw` is a string that contains an `@`.
  - `send(to: Email): string`, which returns `` `sent to ${to}` ``.

  Because `send` accepts only an `Email`, calling it with a plain string must be a compile error. One check parses `"ada@example.com"`, passes the result to `send`, and prints `sent to ada@example.com`. The last passes a plain string to `send`, type-checks that file, and must print exactly:

  ```
  rejected
  ```
setup: |
  mkdir -p /home/learner/lab/runtime-validation/email
hints:
  - "The brand in `string & { readonly __brand: \"Email\" }` is a tag that exists only at compile time. No such property exists at runtime."
  - "In `parseEmail`, after the check, return `raw as Email`. The cast is sound because you checked first."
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
