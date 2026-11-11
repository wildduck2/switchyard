---
id: smart-constructors
title: "Smart constructors"
summary: "A brand on its own only says a value has a type; it does not say the value was ever checked. A smart constructor closes that gap: it is the one function allowed to mint the brand, and it does so only after validating, so the brand comes to mean \"this passed the check.\" This lesson writes a constructor that returns `Email | null`, shows the single `as` hidden inside it as the only assertion in the codebase, builds the type-guard variant that narrows in place, and proves a raw unchecked string can no longer reach a function that wants the branded type."
minutes: 25
objectives:
  - "Write a smart constructor that validates, then mints a brand with a single internal `as`"
  - "Return `Branded | null` to force the caller to handle the invalid case"
  - "Build the type-guard form `(x: string) => x is Branded` that narrows in place"
  - "Confirm a raw string cannot reach a function expecting the brand (`TS2345`)"
  - "Read the brand as a carrier of a proven invariant, not just a distinct type"
sources:
  - title: "TypeScript Handbook: Narrowing (type predicates)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#using-type-predicates
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
resources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The chapter on narrowing and type predicates. The guard form of a smart constructor, `x is Email`, is a user-defined type guard — the same mechanism covered in the module on [[type-guards-and-assertions]], here pointed at a brand."
  - title: "Smart constructors (functional programming)"
    url: https://wiki.haskell.org/Smart_constructors
    kind: reference
    note: "The idea's origin: a constructor that enforces invariants the raw type cannot. The branded-type version is the same discipline — only the constructor mints the type, so holding the type proves the invariant held."
---

## A brand should mean "checked"

Branding so far gives you a distinct type, but the minting `as` is a bare assertion — it asserts the type without looking at the value. `"not an email" as Email` compiles exactly as readily as `"ada@example.com" as Email`. If the brand is to *mean* something — "this really is an email" — then minting must be guarded by a check, and that assertion must live in exactly one place.

That place is a **smart constructor**: a function that validates its input and returns the branded type only when the check passes. Make the failure case explicit by returning `Email | null`:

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

The single `raw as Email` lives inside `toEmail` and runs only on the `includes("@")` branch — so the only way to get an `Email` is to pass the check. A valid address comes back as an `Email` and reaches `send`; an invalid one comes back as `null`, and the `if (good !== null)` narrowing is what lets `good` into `send`. The `bad` value is `null`, printed as `null`.

Because the constructor returns `Email | null`, the caller *cannot* forget the invalid case — reaching the `Email` requires narrowing away the `null` first. The brand now certifies a checked value.

```quiz
id: sc-why-null
question: "Why does `toEmail` return `Email | null` rather than just `Email`?"
options:
  - text: "It forces the caller to handle the invalid case before the value can be used as an `Email`"
    correct: true
  - "`null` is required by the `unique symbol` syntax"
  - "Returning `Email` would be a runtime error"
  - "It makes the function run faster"
explain: "A union with `null` means the caller must narrow away `null` before using the result as an `Email`. That is how the constructor makes validation unavoidable — there is no branded value without passing the check."
```

## The one assertion in the codebase

The point of a smart constructor is concentration. Every `as Brand` is a place the compiler was overruled, so you want as few as possible, each one audited. With a constructor there is exactly **one** assertion per brand — inside the constructor — and every other part of the program obtains the branded type by calling it. A reviewer checks that single function and trusts the brand everywhere else.

Contrast the alternative: scattering `as Email` at call sites. Each is an independent, unchecked claim; one typo (`as Emial`, or asserting an unchecked string) silently mis-brands a value, and there is no single place to look. The constructor turns N assertions into one.

## The type-guard form

Returning `| null` is one shape. The other is a **type guard** — a function whose return type is `x is Email`. It returns a boolean, but when it returns `true` the compiler narrows the argument to `Email` in the calling scope, so you validate and brand in a single `if`:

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

Inside the `if (isEmail(input))` branch, `input` — declared a plain `string` — is narrowed to `Email`, so `send(input)` type-checks with no assertion at the call site at all. The lone `as` is hidden where the guard's body would need it (the compiler trusts the `is Email` predicate). Choose the `| null` form when you want the value transformed and returned; choose the guard when you want to narrow a value you already hold.

```quiz
id: sc-guard
question: "What does the return type `raw is Email` let the compiler do?"
options:
  - text: "Narrow `raw` to `Email` inside the branch where the guard returned `true`"
    correct: true
  - "Convert `raw` into an `Email` object at runtime"
  - "Throw if `raw` is not an `Email`"
  - "Require `raw` to already be an `Email`"
explain: "A type predicate `raw is Email` is a user-defined type guard. When it returns `true`, the compiler treats `raw` as `Email` in that branch — narrowing in place, with no call-site assertion needed."
```

## The gate holds

The payoff is that a raw, unvalidated string can no longer reach a function expecting the brand. Try to skip the constructor and hand `send` a bare string:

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

`TS2345`. Even though `"ada@example.com"` is a perfectly valid address, the compiler rejects it — because *the compiler cannot know it is valid*. The only proof it accepts is that the value came from `toEmail` or passed `isEmail`. That is the discipline paying off: "is this an `Email`?" is no longer a judgment made at every call site, but a single invariant established once and carried by the type. The module on [[runtime-validation]] scales this idea up to whole objects with schema libraries.

```mistakes
- **Minting with a bare `as` at call sites.** That asserts the type without checking the value — the brand stops meaning "validated." Put the one `as` inside a constructor that validates first.
- **Returning `Email` from a constructor that can fail.** If invalid input is possible, return `Email | null` (or throw) so the caller must handle it. A non-optional return hides the failure.
- **Writing the guard body to always return `true`.** `function isEmail(x): x is Email { return true }` brands everything and checks nothing. The predicate must actually validate.
- **Re-validating downstream.** Once a value is an `Email`, trust the type — re-checking it everywhere defeats the purpose. Validate at the boundary, carry the brand inward.
```

## Practice

```task
id: sc-constructor
title: Write a validating constructor
goal: |
  Work in `~/lab/branded-and-nominal-types/ctor`. Write `pin.ts` defining `declare const brand: unique symbol` and `type Pin = string & { [brand]: "Pin" }`, a constructor `function toPin(raw: string): Pin | null` that returns the branded value only when `raw` has length 4 and is all digits (`/^\d{4}$/.test(raw)`) else `null`, and a function `check(p: Pin): string` returning `"pin ok " + p`. Then build `const good = toPin("1234")`, guard it with `if (good !== null) console.log(check(good))`, and `console.log(toPin("12"))`.

  The file must type-check with a bare `tsc --noEmit`, and running it must print exactly:

  ```
  pin ok 1234
  null
  ```
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/ctor
hints:
  - 'Validate with `/^\d{4}$/.test(raw)`, then `return raw as Pin` on success.'
  - 'Return `null` on the failing branch, so the return type is `Pin | null`.'
  - 'Narrow with `if (good !== null)` before calling `check`.'
checks:
  - name: The constructor file type-checks
    run: cd /home/learner/lab/branded-and-nominal-types/ctor && tsc --noEmit pin.ts && echo clean
    expect: clean
  - name: Running it validates and rejects correctly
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
  Still in `~/lab/branded-and-nominal-types/ctor`, write `slug.ts` with `declare const brand: unique symbol`, `type Slug = string & { [brand]: "Slug" }`, a guard `function isSlug(raw: string): raw is Slug` returning `/^[a-z-]+$/.test(raw)`, and a function `route(s: Slug): string` returning `"/" + s`. Hold `const input = "my-post"`, and in an `if (isSlug(input))` branch call `console.log(route(input))`; in the `else` print `console.log("bad slug")`.

  The file must type-check, and running it must print exactly:

  ```
  /my-post
  ```
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/ctor
hints:
  - 'The guard return type is `raw is Slug`.'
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
