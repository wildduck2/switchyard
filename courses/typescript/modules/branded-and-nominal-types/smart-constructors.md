---
id: smart-constructors
title: "Smart constructors"
summary: "A brand on its own says that a value has a type, not that anything checked the value. A smart constructor closes that gap. It is the one function that mints the brand, and it does so only after a check, so the brand comes to mean \"this value passed the check\". This lesson writes a constructor that returns `Email | null`, with the one `as` of the program inside it. It builds the type-guard form that narrows a value in place, and it shows that a string that was never checked can no longer reach a function that wants the branded type."
minutes: 25
objectives:
  - "Write a smart constructor that validates its input and then mints a brand with one `as` inside it"
  - "Return `Branded | null` to force the caller to handle the invalid case"
  - "Build the type-guard form `(x: string) => x is Branded` that narrows in place"
  - "Confirm that a plain string cannot reach a function that expects the brand, with `TS2345`"
  - "Read the brand as proof that a check passed, not only as a distinct type"
sources:
  - title: "TypeScript Handbook: Narrowing (type predicates)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#using-type-predicates
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
resources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The handbook chapter on narrowing. The guard form of a smart constructor, with the return type `raw is Email`, is a user-defined type guard, which the chapter's section on type predicates explains."
  - title: "Smart constructors (functional programming)"
    url: https://wiki.haskell.org/Smart_constructors
    kind: reference
    note: "The Haskell wiki page on smart constructors, the functional programming idea that this lesson borrows. A smart constructor enforces a rule that the plain type cannot express. The branded version works the same way, because only the constructor creates the type, so a value of the type proves that the rule held."
---

## A brand should mean "checked"

So far, branding gives you a distinct type, but the `as` that mints it checks nothing. It asserts the type without looking at the value, so `"not an email" as Email` compiles as easily as `"ada@example.com" as Email`. If the brand is to mean "this value is an email", a check must guard the minting, and the assertion must live in one place.

That place is a *smart constructor*, a function that validates its input and returns the branded type only when the check passes. Return `Email | null` to make the failure case explicit:

```console runnable
$ mkdir -p ~/lab/branded-and-nominal-types/ctor

$ cd ~/lab/branded-and-nominal-types/ctor

$ cat > email.ts <<'EOF'
declare const brand: unique symbol
type Email = string & { [brand]: "Email" }

function toEmail(raw: string): Email | null {
  return raw.includes("@") ? (raw as Email) : null
}

function send(to: Email): string {
  return "sent to " + to
}

const good = toEmail("ada@example.com")
if (good !== null) {
  console.log(send(good))
}

const bad = toEmail("not-an-email")
console.log(bad)
EOF

$ tsc --noEmit email.ts

$ node email.ts
sent to ada@example.com
null
```

The one `raw as Email` is inside `toEmail`, and it runs only when `raw.includes("@")` is true, so the only way to get an `Email` is to pass the check. The check is kept short for the example, and a real one would be stricter. A valid address comes back as an `Email`. The type of `good` is `Email | null`, and the `if (good !== null)` check narrows it to `Email`, so the call `send(good)` type-checks and prints the first line. An invalid address comes back as `null`, so `console.log(bad)` prints `null`.

Because the constructor returns `Email | null`, the caller cannot forget the invalid case. To use the value as an `Email`, the caller must first narrow away the `null`. The brand now marks a value that passed the check.

```quiz
id: sc-why-null
question: "Why does `toEmail` return `Email | null` instead of `Email`?"
options:
  - text: "It forces the caller to handle the invalid case before it can use the value as an `Email`"
    correct: true
  - "`null` is required by the `unique symbol` syntax, because a symbol brand must allow an empty value"
  - "Returning only `Email` would be a runtime error, because an invalid string cannot be returned"
  - "It makes the function faster, because `null` is cheaper to return than a string"
explain: "With a union that includes `null`, the caller must narrow away `null` before it uses the result as an `Email`. That is how the constructor makes validation unavoidable, because no branded value exists without passing the check."
```

## The one assertion in the codebase

A smart constructor puts the assertion in one place. Every `as Brand` is a place where you overrule the compiler, so you want as few of them as possible, and you want to review each one. With a constructor, each brand has one assertion, inside the constructor, and the rest of the program gets the branded type by calling it. A reviewer checks that one function and can trust the brand everywhere else.

The alternative is an `as Email` at every call site. Each one is a separate claim that nobody checks. One assertion on a string that was never validated gives the brand to a bad value, with no error, and there is no single place to look for it. The constructor replaces all of those assertions with one.

## The type-guard form

Returning `Email | null` is one form. The other is a type guard, a function whose return type is `raw is Email`. It returns a boolean, and when it returns `true`, the compiler narrows the argument to `Email` in the calling code, so you validate and brand in one `if`. [[type-guards-and-assertions]] covers type guards in full:

```console runnable
$ cat > guard.ts <<'EOF'
declare const brand: unique symbol
type Email = string & { [brand]: "Email" }

function isEmail(raw: string): raw is Email {
  return raw.includes("@")
}

function send(to: Email): string {
  return "sent to " + to
}

const input = "grace@example.com"
if (isEmail(input)) {
  console.log(send(input))
} else {
  console.log("rejected: " + input)
}
EOF

$ tsc --noEmit guard.ts

$ node guard.ts
sent to grace@example.com
```

Inside the `if (isEmail(input))` branch, the compiler narrows `input` to `"grace@example.com" & { [brand]: "Email" }`, its literal type with the brand added, so `send(input)` type-checks with no assertion at the call site. The guard has no `as` at all. Its return type, `raw is Email`, is the unchecked claim instead, because the compiler trusts the predicate and does not compare it with the body. Choose the `Email | null` form when you want a new value back. Choose the guard when you want to narrow a value that you already hold.

```quiz
id: sc-guard
question: "What does the return type `raw is Email` let the compiler do?"
options:
  - text: "Narrow the argument to `Email` in the branch where the guard returned `true`"
    correct: true
  - "Convert the argument into an `Email` object at runtime, because a predicate wraps the value"
  - "Throw if the argument is not an `Email`, because a predicate works like an assertion function"
  - "Require the argument to be an `Email` already, because the parameter type becomes `Email`"
explain: "A return type such as `raw is Email` is a type predicate, and the function is a user-defined type guard. When it returns `true`, the compiler treats the argument as an `Email` in that branch, with no assertion at the call site."
```

## A plain string cannot reach `send`

The result is that a string that was never checked cannot reach a function that expects the brand. Skip the constructor and pass `send` a plain string:

```console runnable
$ cat > raw.ts <<'EOF'
declare const brand: unique symbol
type Email = string & { [brand]: "Email" }

function send(to: Email): string {
  return "sent to " + to
}

send("ada@example.com")
EOF

$ tsc --noEmit raw.ts
raw.ts(8,6): error TS2345: Argument of type 'string' is not assignable to parameter of type 'Email'.
  Type 'string' is not assignable to type '{ [brand]: "Email"; }'.
```

The position `(8,6)` points at the string on line 8. `"ada@example.com"` is a valid address, but the compiler rejects it, because it cannot know that the string is valid. The only proof that it accepts is a value that came from `toEmail` or passed `isEmail`. The question "is this an `Email`?" is no longer answered at every call site. It is answered once, by the constructor, and the type carries the answer. [[runtime-validation]] applies the same idea to whole objects with schema libraries.

```mistakes
- **Minting with `as` at call sites.** That asserts the type without checking the value, and the brand stops meaning "validated". Put the one `as` inside a constructor that validates first.
- **Returning `Email` from a constructor that can fail.** If invalid input is possible, return `Email | null`, so that the caller must handle the failure, or throw an error. A constructor that always returns an `Email` must brand bad input too.
- **Writing a guard that always returns `true`.** `function isEmail(x: string): x is Email { return true }` brands everything and checks nothing. The compiler accepts it, so the body must do the real check.
- **Validating again further in.** Once a value is an `Email`, trust the type. Checking it again everywhere defeats the purpose. Validate where data enters the program, and let the brand carry the result inward.
```

## Practice

```task
id: sc-constructor
title: Write a validating constructor
goal: |
  Work in `~/lab/branded-and-nominal-types/ctor`. Write `pin.ts` with a declaration `declare const brand: unique symbol`, a type `type Pin = string & { [brand]: "Pin" }`, a constructor `function toPin(raw: string): Pin | null` and a function `check(p: Pin): string` that returns `"pin ok " + p`. `toPin` returns the branded value when `raw` is exactly four digits, which `/^\d{4}$/.test(raw)` checks, and `null` otherwise. End with a constant `const good = toPin("1234")`, the line `if (good !== null) console.log(check(good))` and a call `console.log(toPin("12"))`.

  The file must type-check with `tsc --noEmit`, and the output must be exactly:

  ```
  pin ok 1234
  null
  ```
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/ctor
hints:
  - 'Validate with `/^\d{4}$/.test(raw)`, then `return raw as Pin` on success.'
  - 'Return `null` when the test fails, which the return type `Pin | null` allows.'
  - 'Narrow with `if (good !== null)` before calling `check`.'
checks:
  - name: The constructor file type-checks
    run: cd /home/learner/lab/branded-and-nominal-types/ctor && tsc --noEmit pin.ts && echo clean
    expect: clean
  - name: Running it accepts one pin and rejects the other
    run: cd /home/learner/lab/branded-and-nominal-types/ctor && node pin.ts
    expect: |
      pin ok 1234
      null
solution: |
  cd ~/lab/branded-and-nominal-types/ctor
  cat > pin.ts <<'EOF'
  declare const brand: unique symbol
  type Pin = string & { [brand]: "Pin" }

  function toPin(raw: string): Pin | null {
    return /^\d{4}$/.test(raw) ? (raw as Pin) : null
  }

  function check(p: Pin): string {
    return "pin ok " + p
  }

  const good = toPin("1234")
  if (good !== null) console.log(check(good))
  console.log(toPin("12"))
  EOF
  node pin.ts
```

```task
id: sc-guard-form
title: Validate with a type guard
goal: |
  Work in `~/lab/branded-and-nominal-types/ctor`. Write `slug.ts` with a declaration `declare const brand: unique symbol`, a type `type Slug = string & { [brand]: "Slug" }`, a guard `function isSlug(raw: string): raw is Slug` that returns `/^[a-z-]+$/.test(raw)` and a function `route(s: Slug): string` that returns `"/" + s`. Then declare `const input = "my-post"`. In an `if (isSlug(input))` branch, call `console.log(route(input))`, and in the `else` branch, call `console.log("bad slug")`.

  The file must type-check with `tsc --noEmit`, and the output must be exactly:

  ```
  /my-post
  ```
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/ctor
hints:
  - 'The return type of the guard is `raw is Slug`.'
  - 'Inside the `if`, `input` narrows to `Slug` with no `as` at the call site.'
  - 'Validate with `/^[a-z-]+$/.test(raw)`.'
checks:
  - name: The guard file type-checks
    run: cd /home/learner/lab/branded-and-nominal-types/ctor && tsc --noEmit slug.ts && echo clean
    expect: clean
  - name: It uses a type predicate to narrow
    run: cd /home/learner/lab/branded-and-nominal-types/ctor && grep -q 'raw is Slug' slug.ts && echo ok
    expect: ok
  - name: Running it routes the valid slug
    run: cd /home/learner/lab/branded-and-nominal-types/ctor && node slug.ts
    expect: '/my-post'
solution: |
  cd ~/lab/branded-and-nominal-types/ctor
  cat > slug.ts <<'EOF'
  declare const brand: unique symbol
  type Slug = string & { [brand]: "Slug" }

  function isSlug(raw: string): raw is Slug {
    return /^[a-z-]+$/.test(raw)
  }

  function route(s: Slug): string {
    return "/" + s
  }

  const input = "my-post"
  if (isSlug(input)) {
    console.log(route(input))
  } else {
    console.log("bad slug")
  }
  EOF
  node slug.ts
```
