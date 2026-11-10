---
id: assertion-vs-validation
title: "Assertion versus validation"
summary: "An assertion is a compile-time claim that inspects nothing; validation is a runtime check that actually looks at the value. This lesson draws the line between them, shows a type assertion on `JSON.parse` data compiling cleanly and then crashing on input that does not match, replaces it with a guard that checks the shape and handles the bad case, and states the rule that decides which to use: validate at the boundary where data enters, assert only inside where you already proved the type."
minutes: 25
objectives:
  - "State the difference between a compile-time assertion and a runtime validation"
  - "See a type assertion on parsed data crash when the data does not match"
  - "Validate the same data with a guard that handles the bad case"
  - "Decide which tool to use by where the data comes from"
  - "Recognize a trust boundary as the place validation belongs"
sources:
  - title: "MDN: JSON.parse"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/JSON/parse
  - title: "TypeScript Handbook: Type assertions"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#type-assertions
  - title: "TypeScript Handbook: The unknown type"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#unknown
resources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "Guards and the narrowing they drive are the mechanism of validation in this lesson — a real runtime check that also informs the type."
  - title: "MDN: Trust boundary (input validation)"
    url: https://developer.mozilla.org/en-US/docs/Web/Security
    kind: reference
    note: "Why data crossing into your program — from the network, a file, a user — must be checked. An assertion skips that check; validation is the check."
---

## Two tools, one looks and one does not

Put the two side by side, because the whole lesson is the difference:

- A **type assertion** (`value as T`, `value!`) is a *compile-time claim*. It changes what the compiler believes and emits no code. It inspects nothing at runtime. If the claim is wrong, the program runs on with a mislabelled value until something downstream breaks.
- A **validation** (a type guard, an assertion function, a schema check) is a *runtime check*. It actually examines the value, and it tells the compiler what it found. If the value is wrong, the check catches it then and there.

The two feel similar because both end with the compiler treating a value as a type. The difference is whether anything *looked*. An assertion is you telling the compiler; a validation is the program finding out.

```quiz
id: av-definition
question: "What is the core difference between `value as User` and a guard `isUser(value)`?"
options:
  - text: "`as` is a compile-time claim that inspects nothing; the guard runs a real runtime check on the value"
    correct: true
  - "`as` is slower because it runs a check; the guard is erased"
  - "They are identical; `as` is just shorter"
  - "`as` works on `unknown`, the guard does not"
explain: "An assertion changes the compile-time type and emits no code — nothing examines the value. A guard executes at runtime, inspects the value, and narrows based on what it actually finds."
```

## An assertion on data from outside

`JSON.parse` returns `any`, so the compiler lets you assert any shape onto its result. On data that matches, it works and nothing complains:

```console runnable
$ mkdir -p ~/lab/type-guards-and-assertions/assertion-vs-validation

$ cd ~/lab/type-guards-and-assertions/assertion-vs-validation

$ cat > good.ts <<'EOF'
const raw = '{"name": "Ada"}'
const user = JSON.parse(raw) as { name: string }
console.log(user.name)
EOF

$ node good.ts
Ada
```

`as { name: string }` promised the parsed object has a string `name`. This JSON delivers one, so `user.name` is `"Ada"`. The trouble is that the promise was never checked — and real input is not always well-formed. Feed in a typo and the claim becomes a lie:

```console runnable
$ cat > bad.ts <<'EOF'
const raw = '{"nmae": "Ada"}'
const user = JSON.parse(raw) as { name: string }
console.log(user.name.toUpperCase())
EOF

$ node bad.ts
```
```text
TypeError: Cannot read properties of undefined (reading 'toUpperCase')
```

The key is misspelled `nmae`, so `user.name` is `undefined`, and `.toUpperCase()` on `undefined` throws. The compiler saw none of it — `as` told it `name` was a `string`, so it typed `user.name` as `string` and let the call through. The assertion moved a data problem past the type checker and into a runtime crash. This is the danger of asserting anything that came from outside the program.

## The same data, validated

Replace the assertion with a guard, and the shape is actually checked. Type the parsed value as `unknown` — so the compiler forces you to prove the shape — and let the guard narrow it:

```console runnable
$ cat > validate.ts <<'EOF'
function isUser(v: unknown): v is { name: string } {
  return typeof v === "object" && v !== null &&
    "name" in v && typeof (v as { name: unknown }).name === "string"
}
function readUser(raw: string): string {
  const parsed: unknown = JSON.parse(raw)
  if (isUser(parsed)) {
    return parsed.name
  }
  return "invalid"
}
console.log(readUser('{"name": "Ada"}'))
console.log(readUser('{"nmae": "Ada"}'))
EOF

$ node validate.ts
Ada
invalid
```

The good input returns `"Ada"`; the typo returns `"invalid"` instead of crashing. `isUser` inspected the value — is it an object, non-null, does it have a `name`, is that `name` a string — and only narrowed when every part held. Typing `parsed` as `unknown` is what made this safe: `unknown` cannot be used until it is checked, so the compiler refused to let the raw data through without the guard. The bad case became a branch you handle, not a bug you ship.

```quiz
id: av-json-any
question: "Why is `JSON.parse(raw) as User` risky, while assigning the result to `unknown` first and validating is safe?"
options:
  - text: "`as User` promises a shape nothing checked, so bad data crashes later; `unknown` forces a runtime check before the value is used"
    correct: true
  - "`JSON.parse` returns `User` already, so the `as` is redundant"
  - "`unknown` makes the parse faster"
  - "There is no difference; both crash equally"
explain: "`JSON.parse` returns `any`, which an assertion will shape into anything with no check. Assigning to `unknown` removes that freedom — the value must be validated with a guard before use, so malformed input is caught at the boundary."
```

## The rule: validate at the boundary

The decision is about where the data came from. Draw a line around your program — a **trust boundary**. Anything crossing *in* has a type you are guessing at: a network response, a parsed file, an environment variable, user input, `JSON.parse`. At that boundary, **validate** — a wrong guess there is an attacker's or a typo's crash. Once a value is inside and checked, its type is known, and an assertion about something the compiler cannot see — but you have already proven — is reasonable.

So the two tools are not rivals; they belong in different places. Assert inside, where you know more than the compiler about data you already control. Validate at the edge, where you know less than you are pretending to. Reaching for `as` on data that just entered the program is the single most common way a TypeScript program crashes despite type-checking: the types said it was safe, but no one ever looked. Real projects usually validate with a schema library rather than a hand-written guard, which the [[runtime-validation]] module covers; the principle is identical, only the guard is generated for you.

```mistakes
- **Asserting the result of `JSON.parse`, a `fetch`, or `process.env`.** That data is unverified; `as` ships a crash for the first malformed input. Validate it instead.
- **Typing boundary data as `any` and skipping the check.** `any` disables the checker silently. Type it `unknown` so the compiler forces a validation before use.
- **Thinking a guard is slower or heavier than it is.** A few `typeof` checks cost almost nothing against a network call, and they turn a runtime crash into a handled branch.
- **Validating data you already produced and checked.** Inside the trust boundary, re-checking everything is noise. Validate at the edge once; assert what you have proven after.
```

## Practice

```task
id: av-validate-user
title: Validate parsed data with a guard
goal: |
  Work in `~/lab/type-guards-and-assertions/assertion-vs-validation`. Write `checkuser.ts` with a guard `isUser(v: unknown): v is { name: string }` that checks the value is a non-null object with a string `name`. Write `nameOf(raw: string): string` that parses the JSON into an `unknown`, returns the `name` if the guard accepts it, and returns `"invalid"` otherwise. Call it on `'{"name": "Ada"}'` and `'{"id": 1}'`, printing each result.

  The output must be exactly:

  ```
  Ada
  invalid
  ```
setup: |
  mkdir -p /home/learner/lab/type-guards-and-assertions/assertion-vs-validation
hints:
  - 'Assign the parse result to `const parsed: unknown = JSON.parse(raw)` so the compiler forces the check.'
  - 'The guard checks `typeof v === "object"`, `v !== null`, `"name" in v`, and the `name` is a string.'
  - 'Return `parsed.name` only inside `if (isUser(parsed))`.'
checks:
  - name: The good object returns the name and the bad one returns invalid
    run: cd /home/learner/lab/type-guards-and-assertions/assertion-vs-validation && node checkuser.ts
    expect: |
      Ada
      invalid
  - name: The parsed value is typed unknown, not asserted
    run: cd /home/learner/lab/type-guards-and-assertions/assertion-vs-validation && grep -qE 'parsed.*unknown' checkuser.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/type-guards-and-assertions/assertion-vs-validation
  cat > checkuser.ts <<'EOF'
  function isUser(v: unknown): v is { name: string } {
    return typeof v === "object" && v !== null &&
      "name" in v && typeof (v as { name: unknown }).name === "string"
  }
  function nameOf(raw: string): string {
    const parsed: unknown = JSON.parse(raw)
    if (isUser(parsed)) return parsed.name
    return "invalid"
  }
  console.log(nameOf('{"name": "Ada"}'))
  console.log(nameOf('{"id": 1}'))
  EOF
  node checkuser.ts
```

```task
id: av-assertion-compiles
title: Watch the unsafe assertion type-check
goal: |
  Still in `~/lab/type-guards-and-assertions/assertion-vs-validation`, write `claim.ts` that parses `'{"x": 1}'` into an `unknown`, then uses `as { name: string }` to claim it is a user, and logs `typeof obj`. Confirm it type-checks cleanly under strict — proof that the compiler accepts the unchecked claim even though the data has no `name`.

  Run `tsc --noEmit --strict claim.ts` and confirm it is silent.
setup: |
  mkdir -p /home/learner/lab/type-guards-and-assertions/assertion-vs-validation
hints:
  - 'Start from `const parsed: unknown = JSON.parse(...)`.'
  - 'Then `const obj = parsed as { name: string }`.'
  - 'A clean `tsc --noEmit --strict` prints nothing; print `clean` after it with `&&`.'
checks:
  - name: The unchecked assertion compiles cleanly
    run: cd /home/learner/lab/type-guards-and-assertions/assertion-vs-validation && tsc --noEmit --strict claim.ts && echo clean
    expect: clean
  - name: It uses an as assertion on the parsed value
    run: cd /home/learner/lab/type-guards-and-assertions/assertion-vs-validation && grep -qF 'parsed as' claim.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/type-guards-and-assertions/assertion-vs-validation
  cat > claim.ts <<'EOF'
  const parsed: unknown = JSON.parse('{"x": 1}')
  const obj = parsed as { name: string }
  console.log(typeof obj)
  EOF
  tsc --noEmit --strict claim.ts && echo clean
```
