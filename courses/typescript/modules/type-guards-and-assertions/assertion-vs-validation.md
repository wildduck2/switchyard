---
id: assertion-vs-validation
title: "Assertion versus validation"
summary: "An assertion is a compile-time claim that inspects nothing, while validation is a runtime check that looks at the value. This lesson shows a type assertion on `JSON.parse` data compiling cleanly and then crashing on input that does not match. It replaces the assertion with a guard that checks the shape and handles the bad case. It ends with the rule for choosing between them. Validate at the boundary where data enters, and assert only inside, where you have already proved the type."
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
    note: "Guards and the narrowing they drive are how this lesson validates data. A guard is a runtime check that also tells the compiler the type."
  - title: "MDN: Web security"
    url: https://developer.mozilla.org/en-US/docs/Web/Security
    kind: reference
    note: "MDN's overview of web security, much of which comes down to checking data that crosses into your program from the network, a file or a user. An assertion skips that check, and validation performs it."
---

## Two tools, one looks and one does not

This lesson is about the difference between two tools, so here they are side by side:

- A type assertion, such as `value as T` or `value!`, is a *compile-time claim*. It changes what the compiler believes and emits no code, so nothing inspects the value at runtime. If the claim is wrong, the program runs on with a mislabelled value until something downstream breaks.
- A validation, such as a type guard, an assertion function or a schema check, is a *runtime check*. It examines the value and tells the compiler what it found. If the value is wrong, the check catches it at that point.

The two feel similar because both end with the compiler treating a value as a type. The difference is whether anything looked at the value. With an assertion you tell the compiler, and with a validation the program finds out. An assertion function belongs in the second group despite its name, because its body runs and checks the value.

```quiz
id: av-definition
question: "What is the core difference between `value as User` and a guard `isUser(value)`?"
options:
  - text: "`as` is a compile-time claim that inspects nothing, while the guard runs a check on the value at runtime"
    correct: true
  - "`as` is slower, because it runs a check and the guard is erased"
  - "They are the same, because both narrow the value to `User`"
  - "`as` works on `unknown` and the guard does not, because a guard needs a typed parameter"
explain: "An assertion changes the compile-time type and emits no code, so nothing examines the value. A guard runs at runtime, inspects the value and narrows based on what it finds."
```

## An assertion on data from outside

`JSON.parse` returns `any`, so the compiler accepts any shape you assert onto its result. When the data matches, the program works and nothing complains:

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

The `as { name: string }` promised that the parsed object has a string `name`. This JSON has one, so `user.name` is `"Ada"`. But nothing checked the promise, and real input is not always well formed. Feed in a typo and the claim becomes false:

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

The key is misspelled `nmae`, so `user.name` is `undefined`, and calling `.toUpperCase()` on `undefined` throws. The compiler saw none of it. The `as` told it `name` was a `string`, so it typed `user.name` as `string` and allowed the call. The assertion moved a data problem past the type checker and into a runtime crash. That is the danger of asserting the type of anything that came from outside the program.

## The same data, validated

Replace the assertion with a guard, and the shape gets checked. Type the parsed value as `unknown`, so the compiler makes you prove the shape, and let the guard narrow it:

```console runnable
$ cat > validate.ts <<'EOF'
function isUser(v: unknown): v is { name: string } {
  return typeof v === "object" && v !== null &&
    "name" in v && typeof v.name === "string"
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

The good input returns `"Ada"`, and the typo returns `"invalid"` instead of crashing. `isUser` checked that the value is an object, that it is not null, that it has a `name` and that the `name` is a string, and it narrows only when all four hold. After `"name" in v`, the compiler already knows `v` has a `name` property of type `unknown`, so `typeof v.name` needs no cast. Typing `parsed` as `unknown` is what made this safe. An `unknown` value cannot be used until it is checked, so the compiler would not let the raw data through without the guard. The bad case became a branch the code handles.

```quiz
id: av-json-any
question: "Why is `JSON.parse(raw) as User` risky, while assigning the result to `unknown` first and validating is safe?"
options:
  - text: "Because `as User` promises a shape that nothing checked, so bad data crashes later, while `unknown` forces a check before the value is used"
    correct: true
  - "Because `JSON.parse` already returns `User`, so the `as` is redundant"
  - "Because `unknown` makes the parse faster, so the check costs nothing"
  - "Because both crash on bad data, so there is no difference"
explain: "`JSON.parse` returns `any`, which an assertion will shape into anything with no check. Assigning to `unknown` removes that freedom. The value must be validated with a guard before use, so malformed input is caught at the boundary."
```

## The rule: validate at the boundary

The choice depends on where the data came from. Draw a line around your program, called a *trust boundary*. Anything crossing into the program has a type you are guessing at. That includes a network response, a parsed file, an environment variable, user input and anything from `JSON.parse`. Validate at that boundary, because a wrong guess there turns a typo or an attacker's input into a crash. Once a value is inside and checked, its type is known. Then an assertion about something the compiler cannot see, but you have already proven, is reasonable.

So the two tools are not rivals. They belong in different places. Assert inside, where you know more than the compiler about data you already control. Validate at the edge, where you know less than an assertion would claim. Using `as` on data that just entered the program is a common way for a type-checked program to crash, because the types said it was safe and nothing ever looked. Real projects usually validate with a schema library rather than a hand-written guard, which [[runtime-validation]] covers. The principle is the same, but the check comes from a schema you declare.

```mistakes
- **Asserting the result of `JSON.parse`, a `fetch` or `process.env`.** That data is unverified, and `as` turns the first malformed input into a crash. Validate it instead.
- **Typing boundary data as `any` and skipping the check.** `any` switches off type checking for that value with no warning. Type it `unknown` so the compiler forces a validation before use.
- **Thinking a guard is slower or heavier than it is.** A few `typeof` checks cost almost nothing against a network call, and they turn a runtime crash into a handled branch.
- **Validating data you already produced and checked.** Inside the trust boundary, checking everything again adds noise. Validate once at the edge, and after that assert only what you have proven.
```

## Practice

```task
id: av-validate-user
title: Validate parsed data with a guard
goal: |
  Work in `~/lab/type-guards-and-assertions/assertion-vs-validation`. Write `checkuser.ts` with a guard `isUser(v: unknown): v is { name: string }` that checks the value is a non-null object with a string `name`. Write `nameOf(raw: string): string` that parses the JSON into an `unknown`, returns the `name` if the guard accepts it and returns `"invalid"` otherwise. Call it on `'{"name": "Ada"}'` and `'{"id": 1}'`, printing each result.

  The output must be exactly:

  ```
  Ada
  invalid
  ```
setup: |
  mkdir -p /home/learner/lab/type-guards-and-assertions/assertion-vs-validation
hints:
  - 'Assign the parse result to `const parsed: unknown = JSON.parse(raw)` so the compiler forces the check.'
  - 'The guard checks `typeof v === "object"`, `v !== null` and `"name" in v`, then checks `typeof v.name === "string"`.'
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
      "name" in v && typeof v.name === "string"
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
  Still in `~/lab/type-guards-and-assertions/assertion-vs-validation`, write `claim.ts` that parses `'{"x": 1}'` into an `unknown`, uses `as { name: string }` to claim it is a user and logs `typeof obj`. It type-checks cleanly, which shows that the compiler accepts the unchecked claim even though the data has no `name`.

  Run `tsc --noEmit --strict claim.ts` and confirm it is silent.
setup: |
  mkdir -p /home/learner/lab/type-guards-and-assertions/assertion-vs-validation
hints:
  - 'Start from `const parsed: unknown = JSON.parse(...)`.'
  - 'Then `const obj = parsed as { name: string }`.'
  - 'A clean `tsc --noEmit --strict` prints nothing, so print `clean` after it with `&&`.'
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
