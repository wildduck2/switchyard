---
id: json
title: JSON
summary: "`JSON.stringify` turns a value into a JSON string and `JSON.parse` turns a JSON string back into a value — the pair behind every config file, cache entry and network message. The stringify side is well-typed and has a few surprises worth knowing: `undefined` and functions are dropped, and a `bigint` throws. The parse side has one giant hole: `JSON.parse` returns `any`, so the compiler stops checking the moment data enters your program. This lesson shows both sides honestly, and why the result of a parse is a value you must *check*, not trust."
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
    note: "The whole JSON object and the data format it works with. Background for both halves of this lesson."
  - title: "TypeScript Handbook: The any type"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#any
    kind: reference
    note: "What `any` means and why it switches off checking — exactly what `JSON.parse` hands you, and the reason you must narrow the result."
---

## Stringify: a value to text

`JSON.stringify` serializes a value into a JSON string. Pass an object and get back a compact string; pass a third argument — a number of spaces — and get a pretty-printed one:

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

The first call gives the compact form you send over a network. The second — `JSON.stringify(user, null, 2)` — indents with two spaces per level for a human to read; the `null` in the middle is the "replacer" slot, which you almost always leave as `null`. `stringify` always returns a `string`, so this side is well-typed.

## What stringify silently changes

JSON is a smaller world than JavaScript, and `stringify` quietly drops anything that does not fit. Values that are `undefined` or functions disappear from an object, and become `null` in an array to hold the position. A `Date` serializes to its ISO string, because `Date` defines a `toJSON` method. And a `bigint` has no JSON form at all, so it throws:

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

The `a` and `b` keys are gone; only `c` survives. In the array, the `undefined` became `null`. The `Date` turned into a string — and note it is now *just* a string, so after a round-trip through `parse` you get the text back, not a `Date`. Try to stringify a `bigint` and you get an error instead of a silent drop:

```console runnable
$ cat > bigfail.ts <<'EOF'
console.log(JSON.stringify({ big: 10n }))
EOF

$ node bigfail.ts
```
```text
TypeError: Do not know how to serialize a BigInt
```

So `JSON.stringify` is safe for plain data — strings, numbers, booleans, null, arrays, and plain objects — and lossy or throwing for everything else. Keep what you serialize to plain data and there are no surprises.

```quiz
id: json-stringify-drops
question: "What does `JSON.stringify({ a: undefined, c: 1 })` produce?"
options:
  - text: "`'{\"c\":1}'` — a property whose value is `undefined` is dropped entirely"
    correct: true
  - "`'{\"a\":undefined,\"c\":1}'`"
  - "`'{\"a\":null,\"c\":1}'`"
  - "It throws, because `undefined` is not valid JSON"
explain: "In an object, a property set to `undefined` (or a function) is omitted from the output. In an *array*, the same values become `null` to preserve index positions. Only a `bigint` throws."
```

## Parse: text to a value — and the `any` hole

`JSON.parse` does the reverse: it reads a JSON string and builds the value. It runs fine. The problem is its *type*. The compiler cannot know what shape a string will parse into, so `JSON.parse` is typed to return `any` — the one type that switches off all checking:

```console runnable
$ cat > shape.ts <<'EOF'
const parsed = JSON.parse('{"id":7}')
EOF

$ tsc --declaration --emitDeclarationOnly shape.ts

$ cat shape.d.ts
declare const parsed: any;
```

`any`. And `any` is contagious: every property you read off it is `any` too, so the compiler waves through anything you write, however wrong:

```console runnable
$ cat > trust.ts <<'EOF'
const data = JSON.parse("{}")
console.log(data.a.b.c.d)
EOF

$ tsc --noEmit trust.ts

$ echo "exit $?"
exit 0
```

This compiles cleanly and would crash at runtime with "Cannot read properties of undefined." The compiler offered no help, because `data` is `any` — it reaches four levels deep into an empty object and the type system shrugs. This is the single most common way untyped data sneaks into a "typed" program: it comes in through `JSON.parse` as `any` and spreads. Every network response, every config file, every message read from disk arrives this way.

## Treat parsed data as `unknown`

The fix is to refuse the `any`. Annotate the result as `unknown` — the safe counterpart to `any`, which forces you to check before you use it:

```console runnable
$ cat > safe.ts <<'EOF'
const data: unknown = JSON.parse('{"id":7}')
console.log(data.id)
EOF

$ tsc --noEmit safe.ts
safe.ts(2,13): error TS18046: 'data' is of type 'unknown'.
```

Now the compiler stops you. `TS18046` — you declared `data` as `unknown`, so you cannot read `.id` off it until you have proved it is an object with an `id`. That proof is a runtime check. The difference between `any` and `unknown` is the difference between the compiler assuming you are right and the compiler making you show your work — `unknown` is covered fully in the module [[the-top-and-bottom]].

What does the check look like? At its simplest, `typeof` and property tests — the subject of [[narrowing]] — and for anything non-trivial, a schema validator that parses the `unknown` into a typed value and throws on bad data, which is the module [[runtime-validation]]. The rule to carry out of here: **data from `JSON.parse` is `unknown` until you check it.** Never let it in as `any`.

```quiz
id: json-parse-any
question: "What type does `JSON.parse(text)` return, and why is that a problem?"
options:
  - text: "`any` — it disables checking, so bad property accesses on the result compile and crash at runtime"
    correct: true
  - "`object` — safe, because all JSON is objects"
  - "`unknown` — the compiler forces you to check it"
  - "The exact type of whatever the string contains"
explain: "`JSON.parse` returns `any` because its result shape is unknowable at compile time. `any` spreads through every access and silences the compiler, so untyped data slips into a typed program. Annotate the result as `unknown` and check it before use."
```

```mistakes
- **Trusting `JSON.parse` output as a known shape.** It is `any`. Reading `.user.name` off it compiles even when the data is a number. Annotate as `unknown` and check, or validate with a schema.
- **Asserting instead of checking.** `JSON.parse(s) as User` replaces one lie with another — it tells the compiler a shape you never verified. A wrong assertion is a runtime crash; validate the data instead.
- **Expecting a `Date` to survive a round-trip.** `stringify` turns a `Date` into a string; `parse` gives you the string back, not a `Date`. Rebuild it with `new Date(str)` if you need the object.
- **Stringifying a `bigint`.** It throws "Do not know how to serialize a BigInt." Convert it to a string or a number first if it must be serialized.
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

  Make it type-check cleanly under strict — which it will not do if you read `.port` off the `unknown` without checking first. The output must be exactly:

  ```
  port is 8080
  ```
setup: |
  mkdir -p /home/learner/lab/the-standard-library/json
hints:
  - 'Annotate the parse result: `const data: unknown = JSON.parse(...)`.'
  - 'Guard with `typeof data === "object" && data !== null && "port" in data`.'
  - 'Inside the guard, read the value; a further `typeof` check on the port keeps it typed.'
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
    typeof (data as { port: unknown }).port === "number"
  ) {
    console.log(`port is ${(data as { port: number }).port}`)
  } else {
    console.log("invalid")
  }
  EOF
  node check.ts
```
