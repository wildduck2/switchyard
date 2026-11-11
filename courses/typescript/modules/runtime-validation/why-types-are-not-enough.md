---
id: why-types-are-not-enough
title: "Why types are not enough"
summary: "Types are erased before your program runs, so an annotation is a promise about your code, never a check on the data that arrives at runtime — and the two places that lie most are `JSON.parse`, which hands you `any`, and any value that crossed a network, a file, or `process.env`. This lesson watches a type-clean program crash at runtime because the parsed data did not match its declared type, then shows why typing the boundary as `unknown` instead of `any` turns that silent lie into a compile error you cannot ignore."
minutes: 20
objectives:
  - "Explain that types are erased at runtime, so they cannot check external data"
  - "Show that `JSON.parse` returns `any` and that `any` is believed without checking"
  - "Watch a type-clean program crash because the data did not match its type"
  - "Contrast `any` (a hole) with `unknown` (a wall that forces a check)"
  - "Name the boundaries where validation is needed: parse, network, files, env"
sources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
  - title: "TypeScript Handbook: The unknown type"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#unknown
  - title: "MDN: JSON.parse()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/JSON/parse
resources:
  - title: "TypeScript Handbook: everyday types (any)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#any
    kind: reference
    note: "The reference on `any` and what turning off checking for a value actually means. Read the short `any` section when you want the precise rule for why the crash in this lesson type-checks."
  - title: "MDN: typeof operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/typeof
    kind: reference
    note: "The runtime operator you reach for first when you have to find out what a value really is. Every validator in this module is built on `typeof` checks like these."
---

## Types describe; they do not check

A type annotation is a claim the compiler checks **about your code**. Write `const n: number = "x"` and the compiler rejects it, because the literal `"x"` is not a number. That check happens once, while you type, and then it is over: `tsc` strips every annotation and emits plain JavaScript. At runtime there are no types left to consult — a `number` variable is just a variable, and nothing stops it from holding a string if a string is what actually arrives.

For values you write by hand this never bites you, because the compiler saw them. The danger is data that enters your program from **outside**: a JSON string you parsed, the body of an HTTP response, a line from a file, a value out of `process.env`, a field from a form. None of that was checked by the compiler, because none of it existed when the compiler ran. The type you gave it is a promise about data you have not seen, and the data is under no obligation to keep it.

## `JSON.parse` returns `any`

The clearest example is the one every program uses. Look at the type of `JSON.parse`:

```ts
JSON.parse(text: string): any
```

It returns `any`. That is honest of it — a JSON string can decode to anything, so the standard library cannot promise a shape. But `any` is the one type that switches checking **off**: a value of type `any` can be assigned to any variable, and any property can be read from it, with no complaint. So the moment you assign a parse result to a typed variable, TypeScript believes you.

```console runnable
$ mkdir -p ~/lab/runtime-validation/boundary

$ cd ~/lab/runtime-validation/boundary

$ cat > boundary.ts <<'EOF'
const user: { age: number } = JSON.parse('{"age":"thirty"}')
console.log("age is typed number but holds:", user.age)
console.log(user.age.toFixed(2))
EOF
```

The JSON here is deliberately wrong: `age` is the string `"thirty"`, not a number. But the annotation says `{ age: number }`, and `JSON.parse` returned `any`, so the assignment is allowed. Type-check it:

```console
$ tsc --noEmit boundary.ts
```

Nothing. No error, no output, exit code `0`. The compiler is satisfied — as far as it can see, `user.age` is a `number`, and calling `.toFixed(2)` on a number is correct. The program is type-clean. Now run it:

```console
$ tsx boundary.ts
age is typed number but holds: thirty
/home/learner/lab/runtime-validation/boundary/boundary.ts:3
console.log(user.age.toFixed(2))
                     ^

TypeError: user.age.toFixed is not a function
    at <anonymous> (/home/learner/lab/runtime-validation/boundary/boundary.ts:3:22)
    …
```

The first line already shows the problem: `user.age` prints `thirty`, a string. The second line crashes, because strings have no `.toFixed`. The type said `number`, the data said `"thirty"`, and the type lost — at runtime the data always wins. The compiler never had a chance, because it checked your code against a type you invented, not against the bytes that showed up.

## `any` is a hole; `unknown` is a wall

The fix starts with refusing the lie. TypeScript has a second type for "I don't know what this is": `unknown`. It holds any value, exactly like `any`, but with the opposite attitude — you cannot **use** an `unknown` until you have proven what it is. Type the boundary as `unknown` and the dangerous line stops compiling:

```console runnable
$ cat > wall.ts <<'EOF'
const data: unknown = JSON.parse('{"age":"thirty"}')
console.log(data.age)
EOF
```

```console
$ tsc --noEmit wall.ts
wall.ts(2,13): error TS18046: 'data' is of type 'unknown'.
```

Now the compiler stops you at the boundary. You cannot read `.age`, because `data` might not have an `.age`; you cannot do anything with it until you narrow it to a known shape with a runtime check. `unknown` turns "trust me" into "prove it". That proof — the runtime check that both guards against bad data and tells the compiler what you now know — is **validation**, and building it well is the rest of this module.

## Where the boundary is

Validation belongs wherever data crosses into your program from somewhere the compiler could not see:

- **Parsing**: `JSON.parse`, `YAML.parse`, a CSV reader — all return `any` or a loose type.
- **The network**: a `fetch` response body is whatever the server sent, which may not be what its docs promise.
- **Files**: a config file on disk may be hand-edited and malformed.
- **The environment**: `process.env` values are all `string | undefined`, including the ones you treat as numbers.
- **User input**: a form field, a CLI argument, a query parameter.

Inside that boundary, once a value has been validated, static types are enough and you can trust them completely. The job is to make the boundary narrow and explicit: one checked gate, and honest types everywhere behind it. The next lesson gives that gate its guiding principle — **parse, don't validate**.

```quiz
id: wtne-json-parse-type
question: "What type does `JSON.parse` return, and why does that let a wrong-typed value compile?"
options:
  - text: "`any` — a value of type `any` can be assigned to any typed variable with no check, so the compiler believes the annotation you gave the result"
    correct: true
  - "`unknown` — the compiler trusts `unknown` values and assigns them freely"
  - "`object` — every parsed value is an object, so property access is always allowed"
  - "`string` — the input was a string, so the output keeps that type"
explain: "`JSON.parse(text: string): any`. `any` turns checking off for that value, so assigning it to `{ age: number }` is accepted even when the runtime value is a string. `unknown` would have forced a check first."
```

```quiz
id: wtne-any-vs-unknown
question: "What is the practical difference between typing a boundary value as `any` versus `unknown`?"
options:
  - text: "`any` lets you use the value with no check (a hole in the type system); `unknown` holds any value but forbids using it until you narrow it with a runtime check (a wall)"
    correct: true
  - "They are identical; `unknown` is just a newer spelling of `any`"
  - "`unknown` allows property access but `any` does not"
  - "`any` is checked at runtime; `unknown` is checked at compile time"
explain: "Both can hold any value. The difference is what you may do next: `any` permits everything with no proof, while `unknown` permits nothing until you prove the shape, which is exactly the check you want at a boundary."
```

```mistakes
- **Trusting a type annotation on parsed data.** Writing `const u: User = JSON.parse(body)` does not make the data a `User`; it only silences the compiler. The annotation is a wish, and `JSON.parse` returning `any` grants it without checking.
- **Thinking `tsc` passing means the program is safe.** `tsc` checks your code against your types. It cannot check that external data matches those types, because the data is not there when it runs. A green type-check and a runtime `TypeError` live together comfortably.
- **Reaching for `any` to make an error go away.** Every `any` at a boundary is a place the compiler has stopped helping you. Prefer `unknown`, which keeps the value but makes you earn the right to use it.
- **Validating only in development.** The data that breaks you is the data you did not imagine: a renamed field, a null where you expected a string, a number sent as text. Those arrive in production, from systems you do not control.
```

```task
id: wtne-reveal-the-lie
title: Reveal the lie at runtime
goal: |
  Work in `~/lab/runtime-validation/reveal`. Create `reveal.ts` that parses the JSON string `'{"count":"5"}'`, assigns the result to a variable typed `{ count: number }`, and then prints the **runtime** type of the `count` field with `typeof`.

  The program must type-check clean with `tsc --noEmit reveal.ts`, and when run with `tsx reveal.ts` it must print `string` — proving the value is not the `number` its type claims.
setup: |
  mkdir -p /home/learner/lab/runtime-validation/reveal
hints:
  - "Assign the parse result to the typed variable, then log `typeof value.count`."
  - "`JSON.parse` returns `any`, so the typed assignment will compile with no error."
  - "`typeof \"5\"` is the string `\"string\"`, which is the whole point."
checks:
  - name: reveal.ts type-checks clean
    run: 'cd /home/learner/lab/runtime-validation/reveal && tsc --noEmit reveal.ts && echo ok'
    expect: ok
  - name: it prints the real runtime type, string
    run: 'cd /home/learner/lab/runtime-validation/reveal && tsx reveal.ts'
    expect: string
solution: |
  cd ~/lab/runtime-validation/reveal
  cat > reveal.ts <<'EOF'
  const value: { count: number } = JSON.parse('{"count":"5"}')
  console.log(typeof value.count)
  EOF
  tsc --noEmit reveal.ts
  tsx reveal.ts
```

```task
id: wtne-wall-with-unknown
title: Make the boundary a wall
goal: |
  Work in `~/lab/runtime-validation/guarded`. Create `guarded.ts` that parses `'{"count":"5"}'` into a variable typed `unknown`, then uses a `typeof` check to narrow it: if the parsed value is an object with a numeric `count`, print `count is <n>`; otherwise print `invalid`.

  Because the data is wrong, running `tsx guarded.ts` must print `invalid`. The file must also type-check clean — reading `count` is only allowed once you have narrowed the value.
setup: |
  mkdir -p /home/learner/lab/runtime-validation/guarded
hints:
  - "Start from `const data: unknown = JSON.parse(...)`."
  - "Narrow in steps: `typeof data === \"object\" && data !== null && \"count\" in data`."
  - "After that, `(data as { count: unknown }).count` is still `unknown`; check `typeof ... === \"number\"` before printing."
checks:
  - name: guarded.ts type-checks clean
    run: 'cd /home/learner/lab/runtime-validation/guarded && tsc --noEmit guarded.ts && echo ok'
    expect: ok
  - name: bad data is rejected at runtime
    run: 'cd /home/learner/lab/runtime-validation/guarded && tsx guarded.ts'
    expect: invalid
solution: |
  cd ~/lab/runtime-validation/guarded
  cat > guarded.ts <<'EOF'
  const data: unknown = JSON.parse('{"count":"5"}')

  if (
    typeof data === "object" &&
    data !== null &&
    "count" in data &&
    typeof (data as { count: unknown }).count === "number"
  ) {
    console.log("count is", (data as { count: number }).count)
  } else {
    console.log("invalid")
  }
  EOF
  tsc --noEmit guarded.ts
  tsx guarded.ts
```
