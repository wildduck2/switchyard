---
id: why-types-are-not-enough
title: "Why types are not enough"
summary: "Types are erased before your program runs, so an annotation is a promise about your code, never a check on the data that arrives at runtime. The places that lie most are `JSON.parse`, which hands you `any`, and any value that crossed a network, a file or `process.env`. This lesson watches a type-clean program crash at runtime because the parsed data did not match its declared type. It then shows how typing the boundary as `unknown` instead of `any` turns that silent lie into a compile error that you cannot ignore, and how a chain of narrowing checks proves the shape."
minutes: 20
objectives:
  - "Explain that types are erased at runtime, so they cannot check external data"
  - "Show that `JSON.parse` returns `any` and that `any` is believed without checking"
  - "Watch a type-clean program crash because the data did not match its type"
  - "Contrast `any`, a hole, with `unknown`, a wall that forces a check"
  - "Narrow an `unknown` value step by step until a field can be read"
  - "Name the boundaries where validation is needed, such as parsing, the network, files and the environment"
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
    note: "The reference on `any` and what turning off checking for a value actually means. Read the short `any` section for the precise rule behind why the crash in this lesson type-checks."
  - title: "MDN: typeof operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/typeof
    kind: reference
    note: "The runtime operator that you reach for first when you have to find out what a value really is. Every validator in this module is built on `typeof` checks like these."
---

## Types describe, they do not check

A type annotation is a claim that the compiler checks about your code. Write `const n: number = "x"`, and the compiler rejects it, because the literal `"x"` is not a number. That check happens once, while you write the code, and then it is over. `tsc` strips every annotation and emits plain JavaScript. At runtime, there are no types left to consult. A `number` variable is just a variable, and nothing stops it from holding a string if a string is what actually arrives.

For values that you write by hand, this never bites you, because the compiler saw them. The danger is data that enters your program from outside, such as a JSON string that you parsed, the body of an HTTP response, a line from a file, a value from `process.env` or a field from a form. The compiler checked none of that, because none of it existed when the compiler ran. The type that you gave it is a promise about data that you have not seen, and the data is under no obligation to keep it.

## `JSON.parse` returns `any`

The clearest example is the one that every program uses. Look at the type of `JSON.parse`.

```ts
JSON.parse(text: string): any
```

It returns `any`, and that is honest of it, because a JSON string can decode to anything, so the standard library cannot promise a shape. But `any` is the one type that switches checking off. A value of type `any` can be assigned to any variable, and any property can be read from it, with no complaint. So the moment you assign a parse result to a typed variable, TypeScript believes you.

```console runnable
$ mkdir -p ~/lab/runtime-validation/boundary

$ cd ~/lab/runtime-validation/boundary

$ cat > boundary.ts <<'EOF'
const user: { age: number } = JSON.parse('{"age":"thirty"}')
console.log("age is typed number but holds:", user.age)
console.log(user.age.toFixed(2))
EOF
```

These commands print nothing. The JSON here is deliberately wrong, because `age` is the string `"thirty"`, not a number. But the annotation says `{ age: number }`, and `JSON.parse` returned `any`, so the assignment is allowed. Type-check it.

```console
$ tsc --noEmit boundary.ts
$ echo $?
0
```

No error, no output and exit status `0`. The compiler is satisfied. As far as it can see, `user.age` is a `number`, and calling `.toFixed(2)` on a number is correct. The program is type-clean. Now run it.

```console
$ tsx boundary.ts
age is typed number but holds: thirty
/home/learner/lab/runtime-validation/boundary/boundary.ts:3
console.log(user.age.toFixed(2))
                     ^

TypeError: user.age.toFixed is not a function
    at <anonymous> (/home/learner/lab/runtime-validation/boundary/boundary.ts:3:22)
    …

Node.js v24.22.2
$ echo $?
1
```

The first line already shows the problem, because `user.age` prints `thirty`, a string. The next block is how Node reports the crash. It names the file and line 3, prints that line and puts a `^` under `toFixed`, the call that failed. `TypeError: user.age.toFixed is not a function` is the error itself, because strings have no `.toFixed`. The stack trace under it runs to about a dozen lines, trimmed here, and most of them are the module loader of Node and of `tsx`. The last line is the version of Node that ran the file, and the exit status is `1`.

The type said `number`, the data said `"thirty"`, and the type lost. At runtime, the data always wins. The compiler never had a chance, because it checked your code against a type that you invented, not against the bytes that showed up.

## `any` is a hole, `unknown` is a wall

The fix starts with refusing the lie. TypeScript has a second type for a value that you know nothing about, `unknown`. It holds any value, exactly like `any`, but with the opposite attitude. You cannot use an `unknown` until you have proven what it is. Type the boundary as `unknown`, and the dangerous line stops compiling.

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

`wall.ts(2,13)` is line 2, column 13, the `data` in `data.age`. `TS18046` is the error for using an `unknown` value, and the run exits with `1`. Now the compiler stops you at the boundary. You cannot read `.age`, because `data` might not have one, and you cannot do anything with the value until you narrow it to a known shape with a runtime check. `unknown` turns "trust me" into "prove it".

The proof is a chain of the narrowing checks from [[narrowing]]. Each check rules out one wrong shape, and after each one, the compiler knows a little more.

```console runnable
$ cat > narrow.ts <<'EOF'
const data: unknown = JSON.parse('{"age":"thirty"}')

if (
  typeof data === "object" &&
  data !== null &&
  "age" in data &&
  typeof data.age === "number"
) {
  console.log("age is", data.age.toFixed(2))
} else {
  console.log("rejected:", JSON.stringify(data))
}
EOF
```

```console
$ tsc --noEmit narrow.ts
$ tsx narrow.ts
rejected: {"age":"thirty"}
```

`tsc` prints nothing, so the file type-checks, and the run takes the `else` branch, because `age` is a string. `typeof data === "object"` narrows `data` to `object | null`, and `data !== null` removes the `null`. Stop there, and `data.age` is still an error, `Property 'age' does not exist on type 'object'`. The `"age" in data` check is what adds the property. It narrows `data` to an object with an `age` key of type `unknown`, and `typeof data.age === "number"` narrows that key to `number`, so `data.age.toFixed(2)` compiles inside the `if`. Change the JSON to `{"age":30}`, and the same program prints `age is 30.00`.

That proof is *validation*, a runtime check that guards against bad data and tells the compiler what you now know. Building it well is the rest of this module.

## Where the boundary is

Validation belongs wherever data crosses into your program from somewhere the compiler could not see.

- Parsing, such as `JSON.parse`, `YAML.parse` or a CSV reader, which return `any` or a loose type.
- The network, because a `fetch` response body is whatever the server sent, which may not be what its documentation promises.
- Files, because a config file on disk may be edited by hand and malformed.
- The environment, because every value in `process.env` is `string | undefined`, including the ones that you treat as numbers.
- User input, such as a form field, a command-line argument or a query parameter.

Inside that boundary, once a value has been validated, static types are enough, and you can trust them completely. The job is to make the boundary narrow and explicit, with one checked gate and honest types everywhere behind it. The next lesson gives that gate its guiding principle, *parse, don't validate*.

```quiz
id: wtne-json-parse-type
question: "What type does `JSON.parse` return, and why does that let a value of the wrong type compile?"
options:
  - text: "`any`, because a value of type `any` can be assigned to any typed variable with no check, so the compiler believes the annotation that you gave the result"
    correct: true
  - "`unknown`, because the compiler trusts `unknown` values and assigns them freely"
  - "`object`, because every parsed value is an object, so property access is always allowed"
  - "`string`, because the input was a string, so the output keeps that type"
explain: "The signature is `JSON.parse(text: string): any`. `any` turns checking off for that value, so assigning it to `{ age: number }` is accepted even when the runtime value is a string. `unknown` would have forced a check first."
```

```quiz
id: wtne-any-vs-unknown
question: "What is the practical difference between typing a boundary value as `any` and as `unknown`?"
options:
  - text: "`any` lets you use the value with no check, and `unknown` forbids using it until you narrow it, because `unknown` is a wall where `any` is a hole"
    correct: true
  - "They are identical, because `unknown` is just a newer spelling of `any`"
  - "`unknown` allows property access but `any` does not, because `any` is stricter"
  - "`any` is checked at runtime and `unknown` at compile time, because each type picks its own phase"
explain: "Both can hold any value. The difference is what you may do next. `any` permits everything with no proof, while `unknown` permits nothing until you prove the shape, which is exactly the check that you want at a boundary."
```

```mistakes
- **Trusting a type annotation on parsed data.** Writing `const u: User = JSON.parse(body)` does not make the data a `User`. It only silences the compiler. The annotation is a wish, and `JSON.parse` grants it without checking, because it returns `any`.
- **Thinking that a passing `tsc` means that the program is safe.** `tsc` checks your code against your types. It cannot check that external data matches those types, because the data is not there when it runs. A clean type-check and a runtime `TypeError` live together comfortably.
- **Reaching for `any` to make an error go away.** Every `any` at a boundary is a place where the compiler has stopped helping you. Prefer `unknown`, which keeps the value but makes you earn the right to use it.
- **Validating only in development.** The data that breaks you is the data that you did not imagine, such as a renamed field, a `null` where you expected a string or a number sent as text. Those arrive in production, from systems that you do not control.
```

```task
id: wtne-reveal-the-lie
title: Reveal the lie at runtime
goal: |
  Work in `~/lab/runtime-validation/reveal`. Create `reveal.ts` that parses the JSON string `'{"count":"5"}'`, assigns the result to a variable typed `{ count: number }` and then prints the runtime type of the `count` field with `typeof`.

  One check runs `tsc --noEmit reveal.ts`, which must pass, and prints `ok`. The last runs `tsx reveal.ts`, which proves that the value is not the `number` that its type claims, and must print exactly:

  ```
  string
  ```
setup: |
  mkdir -p /home/learner/lab/runtime-validation/reveal
hints:
  - "Assign the parse result to the typed variable, then log `typeof value.count`."
  - "`JSON.parse` returns `any`, so the typed assignment will compile with no error."
  - "`typeof \"5\"` is the string `\"string\"`, and printing it is the proof."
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
  Work in `~/lab/runtime-validation/guarded`. Create `guarded.ts` that parses `'{"count":"5"}'` into a variable typed `unknown`, then narrows it with runtime checks. If the parsed value is an object with a numeric `count`, print `count is <n>`, and otherwise print `invalid`. Reading `count` is only allowed once you have narrowed the value.

  One check runs `tsc --noEmit guarded.ts`, which must pass, and prints `ok`. The last runs `tsx guarded.ts`, where the data is wrong, and must print exactly:

  ```
  invalid
  ```
setup: |
  mkdir -p /home/learner/lab/runtime-validation/guarded
hints:
  - "Start from `const data: unknown = JSON.parse(...)`."
  - "Narrow in steps: `typeof data === \"object\" && data !== null && \"count\" in data`."
  - "After the `in` check, `data.count` has the type `unknown`, so check `typeof data.count === \"number\"` before you print it."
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
