---
id: json
title: JSON
summary: "`JSON.stringify` turns a value into a JSON string, and `JSON.parse` turns a JSON string back into a value. Config files, cache entries and network messages all go through this pair. The stringify side is well typed but has a few surprises. `undefined` and functions are dropped, and a `bigint` throws. The parse side has a large hole, because `JSON.parse` returns `any`, so the compiler stops checking the moment data enters your program. This lesson covers both sides, and why you must check the result of a parse before you trust it."
minutes: 25
objectives:
  - "Serialize a value with `JSON.stringify`, including pretty-printing with an indent"
  - "Know what `stringify` drops (`undefined`, functions) and what throws (`bigint`)"
  - "Parse a JSON string with `JSON.parse`"
  - "Explain why `JSON.parse` returns `any` and the danger that creates"
  - "Treat parsed data as `unknown` and check it before use"
sources:
  - title: "MDN: JSON.stringify"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/JSON/stringify
  - title: "MDN: JSON.parse"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/JSON/parse
resources:
  - title: "MDN: JSON"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/JSON
    kind: docs
    note: "The whole JSON object and the data format it works with, as background for both halves of this lesson."
  - title: "TypeScript Handbook: The any type"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#any
    kind: reference
    note: "What `any` means and why it switches off checking. It is the type `JSON.parse` hands you, and the reason you must narrow the result."
---

## Stringify: a value to text

`JSON.stringify` serializes a value into a JSON string. Pass an object and you get back a compact string. Pass a third argument, a number of spaces, and you get an indented one:

```console runnable
$ mkdir -p ~/lab/the-standard-library/json

$ cd ~/lab/the-standard-library/json

$ cat > write.ts <<'EOF'
const user = { id: 7, name: "duck", tags: ["a", "b"] }
console.log(JSON.stringify(user))
console.log(JSON.stringify(user, null, 2))
EOF

$ node write.ts
{"id":7,"name":"duck","tags":["a","b"]}
{
  "id": 7,
  "name": "duck",
  "tags": [
    "a",
    "b"
  ]
}
```

The first call gives the compact form you send over a network. The second, `JSON.stringify(user, null, 2)`, indents with two spaces per level for a person to read. The `null` in the middle fills the replacer slot, which you can usually leave as `null`. `stringify` is typed to return a `string`, so this side is well typed. One gap remains: `JSON.stringify(undefined)` returns `undefined` at runtime, which the type does not admit.

## What stringify drops or changes

JSON has fewer types than JavaScript, and `stringify` drops anything that does not fit without telling you. Properties whose value is `undefined` or a function disappear from an object, and the same values become `null` in an array to keep the positions. A `Date` serializes to its ISO string, because `Date` defines a `toJSON` method:

```console runnable
$ cat > quirks.ts <<'EOF'
console.log(JSON.stringify({ a: undefined, b: () => {}, c: 1 }))
console.log(JSON.stringify([undefined, 1]))
console.log(JSON.stringify({ when: new Date("2026-01-15T09:30:00Z") }))
EOF

$ node quirks.ts
{"c":1}
[null,1]
{"when":"2026-01-15T09:30:00.000Z"}
```

The `a` and `b` keys are gone, and only `c` survives. In the array, the `undefined` became `null`. The `Date` turned into a plain string, so after a round trip through `parse` you get the text back, not a `Date`. A `bigint` has no JSON form at all, so instead of dropping it, `stringify` throws:

```console runnable
$ cat > bigfail.ts <<'EOF'
console.log(JSON.stringify({ big: 10n }))
EOF

$ node bigfail.ts
```
```text
TypeError: Do not know how to serialize a BigInt
```

An object that refers to itself throws as well, with `TypeError: Converting circular structure to JSON`. Numbers can change too, because `NaN` and `Infinity` have no JSON form and become `null`. So `JSON.stringify` is safe for plain data: strings, finite numbers, booleans, null, arrays and plain objects, with no cycles. Everything else is dropped, changed or throws.

```quiz
id: json-stringify-drops
question: "What does `JSON.stringify({ a: undefined, c: 1 })` produce?"
options:
  - text: "`'{\"c\":1}'`, because a property whose value is `undefined` is dropped"
    correct: true
  - "`'{\"a\":undefined,\"c\":1}'`, because `stringify` writes every property it is given"
  - "`'{\"a\":null,\"c\":1}'`, because `undefined` becomes `null`"
  - "It throws, because `undefined` is not valid JSON"
explain: "In an object, a property set to `undefined` or to a function is left out of the output. In an array, the same values become `null` to keep the index positions. A `bigint` throws, and so does an object that refers to itself."
```

## Parse: text to a value, and the `any` hole

`JSON.parse` does the reverse. It reads a JSON string and builds the value, and at runtime it works well. The problem is its type. The compiler cannot know what shape a string will parse into, so `JSON.parse` is typed to return `any`, the type that switches off checking:

```console runnable
$ cat > shape.ts <<'EOF'
const parsed = JSON.parse('{"id":7}')
EOF

$ tsc --declaration --emitDeclarationOnly shape.ts

$ cat shape.d.ts
declare const parsed: any;
```

The type is `any`, and `any` spreads. Every property you read off it is `any` too, so the compiler accepts anything you write, however wrong:

```console runnable
$ cat > trust.ts <<'EOF'
const data = JSON.parse("{}")
console.log(data.a.b.c.d)
EOF

$ tsc --noEmit trust.ts

$ echo "exit $?"
exit 0
```

This compiles cleanly, but at runtime it throws `TypeError: Cannot read properties of undefined (reading 'b')`. The compiler gave no warning, because `data` is `any`. The code reads four levels deep into an empty object and nothing checks it. This is a common way for untyped data to get into a typed program. It comes in through `JSON.parse` as `any` and spreads from there. Network responses, config files and messages read from disk all arrive this way.

## Treat parsed data as `unknown`

The fix is to refuse the `any`. Annotate the result as `unknown`, the safe counterpart to `any`, which forces you to check before you use it:

```console runnable
$ cat > safe.ts <<'EOF'
const data: unknown = JSON.parse('{"id":7}')
console.log(data.id)
EOF

$ tsc --noEmit safe.ts
safe.ts(2,13): error TS18046: 'data' is of type 'unknown'.
```

Now the compiler stops you with `TS18046`. You declared `data` as `unknown`, so you cannot read `.id` from it until you have shown that it is an object with an `id`, and that takes a runtime check. With `any` the compiler assumes you are right. With `unknown` it makes you prove it. [[the-top-and-bottom]] covers `unknown` in full.

What does the check look like? For a small shape, `typeof` and property tests do it, and [[narrowing]] covers them. For anything larger, a schema validator parses the `unknown` into a typed value and throws on bad data, which [[runtime-validation]] covers. Either way, treat data from `JSON.parse` as `unknown` until you have checked it, and never let it in as `any`.

```quiz
id: json-parse-any
question: "What type does `JSON.parse(text)` return, and why is that a problem?"
options:
  - text: "`any`, which disables checking, so a bad property access on the result compiles and crashes at runtime"
    correct: true
  - "`object`, which is safe because all JSON is objects"
  - "`unknown`, so the compiler forces you to check it"
  - "The exact type of whatever the string contains, because the compiler reads the string"
explain: "`JSON.parse` returns `any` because the shape of its result cannot be known at compile time. `any` spreads through every access and silences the compiler, so untyped data slips into a typed program. Annotate the result as `unknown` and check it before use."
```

```mistakes
- **Trusting `JSON.parse` output as a known shape.** It is `any`. Reading `.user.name` off it compiles even when the data is a number. Annotate it as `unknown` and check it, or validate it with a schema.
- **Asserting instead of checking.** `JSON.parse(s) as User` tells the compiler a shape you never verified, which is no better than `any`. If the data is wrong, the program fails later, far from the parse. Validate the data instead.
- **Expecting a `Date` to survive a round trip.** `stringify` turns a `Date` into a string, and `parse` gives you the string back, not a `Date`. Rebuild it with `new Date(str)` if you need the object.
- **Stringifying a `bigint`.** It throws `TypeError: Do not know how to serialize a BigInt`. Convert it to a string first, or to a number if it fits in one safely.
```

## Practice

```task
id: json-roundtrip
title: Round-trip a config object
goal: |
  Work in `~/lab/the-standard-library/json`. Write `roundtrip.ts` that defines a config object `{ host: "localhost", port: 8080 }`, serializes it with `JSON.stringify`, parses it back, and prints the parsed `port`.

  Print the compact JSON string on the first line and the port on the second. The output must be exactly:

  ```
  {"host":"localhost","port":8080}
  8080
  ```
setup: |
  mkdir -p /home/learner/lab/the-standard-library/json
hints:
  - 'Stringify with `JSON.stringify(config)` and print it.'
  - 'Parse the string back with `JSON.parse(...)`.'
  - 'Read `.port` off the parsed value and print it.'
checks:
  - name: It prints the JSON string then the parsed port
    run: cd /home/learner/lab/the-standard-library/json && node roundtrip.ts
    expect: |
      {"host":"localhost","port":8080}
      8080
  - name: It uses both stringify and parse
    run: cd /home/learner/lab/the-standard-library/json && grep -q 'JSON.stringify' roundtrip.ts && grep -q 'JSON.parse' roundtrip.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-standard-library/json
  cat > roundtrip.ts <<'EOF'
  const config = { host: "localhost", port: 8080 }
  const text = JSON.stringify(config)
  console.log(text)
  const back = JSON.parse(text)
  console.log(back.port)
  EOF
  node roundtrip.ts
```

```task
id: json-check-unknown
title: Parse into unknown and check
goal: |
  Still in `~/lab/the-standard-library/json`, write `check.ts` that parses `'{"port":8080}'` into a value annotated `unknown`, then checks at runtime that it is an object with a numeric `port` before printing `port is 8080`. If the check fails, print `invalid`.

  It must type-check under strict mode, which it will not do if you read `.port` from the `unknown` before checking. The output must be exactly:

  ```
  port is 8080
  ```
setup: |
  mkdir -p /home/learner/lab/the-standard-library/json
hints:
  - 'Annotate the parse result: `const data: unknown = JSON.parse(...)`.'
  - 'Guard with `typeof data === "object" && data !== null && "port" in data`.'
  - 'Add `typeof data.port === "number"` to the guard. Inside it, `data.port` is a `number`.'
checks:
  - name: It type-checks cleanly under strict
    run: cd /home/learner/lab/the-standard-library/json && tsc --noEmit --strict check.ts && echo clean
    expect: clean
  - name: It parses into unknown, not any
    run: cd /home/learner/lab/the-standard-library/json && grep -q 'unknown' check.ts && echo ok
    expect: ok
  - name: Running it reports the port
    run: cd /home/learner/lab/the-standard-library/json && node check.ts
    expect: "port is 8080"
solution: |
  cd ~/lab/the-standard-library/json
  cat > check.ts <<'EOF'
  const data: unknown = JSON.parse('{"port":8080}')
  if (
    typeof data === "object" &&
    data !== null &&
    "port" in data &&
    typeof data.port === "number"
  ) {
    console.log(`port is ${data.port}`)
  } else {
    console.log("invalid")
  }
  EOF
  node check.ts
```
