---
id: why-nominal-typing
title: "Why nominal typing"
summary: "Structural typing treats two types with the same shape as the same type, which is usually what you want — but when two values are both `string` or both `number` and yet must never be mixed, like a user id and an order id, the compiler sees no difference and waves the swap through. This lesson shows the bug that compiles clean because a type alias is only a label on a shared shape, demonstrates the same trap with numeric units, and names what a nominal type system would do instead — the gap the rest of this module fills by hand."
minutes: 22
objectives:
  - "Explain that a type alias is a label on a shape, not a distinct type"
  - "See two differently-named aliases of `string` accept each other with no error"
  - "Recognize the same mix-up risk across numeric units like meters and seconds"
  - "State what nominal typing would catch that structural typing does not"
  - "Name the three places a mis-typed primitive tends to slip through"
sources:
  - title: "TypeScript Handbook: Type Compatibility"
    url: https://www.typescriptlang.org/docs/handbook/type-compatibility.html
  - title: "TypeScript Handbook: TypeScript for Java/C# Programmers"
    url: https://www.typescriptlang.org/docs/handbook/typescript-in-5-minutes-oop.html
resources:
  - title: "TypeScript Handbook: Everyday Types (type aliases)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#type-aliases
    kind: docs
    note: "The reference for what a type alias is — a new name for a type, not a new type. This lesson's whole problem follows from that one fact, so read the alias section if the distinction feels slippery."
  - title: "Wikipedia: Nominal type system"
    url: https://en.wikipedia.org/wiki/Nominal_type_system
    kind: reference
    note: "Background on the nominal-versus-structural distinction across languages. TypeScript is structural; Java, C# and Rust are nominal for their named types. The contrast is what the rest of this module works around."
---

## A type alias is a label, not a new type

You have seen `type` used to name a shape:

```console
type UserId = string
```

It is tempting to read that as "`UserId` is a new, distinct kind of string." It is not. A type alias creates a **name for an existing type**, and the name and the type are interchangeable everywhere. `UserId` *is* `string` — the alias is a label you can hang on the same shape for readability, nothing more. TypeScript's assignability is **structural**: two types are compatible when their shapes match, and the declared names play no part in the decision. So two aliases of `string` are, to the compiler, the same type.

That is usually exactly what you want. But it means the compiler cannot tell a `UserId` from any other string — including strings that represent completely different things and must never be confused.

## The bug that compiles clean

Here are two ids. Both are strings; both get their own alias to document intent. One function wants a user id. Watch what happens when an order id is handed to it instead:

```console runnable
$ mkdir -p ~/lab/branded-and-nominal-types/why

$ cd ~/lab/branded-and-nominal-types/why

$ cat > mixup.ts <<'EOF'
type UserId = string
type OrderId = string

function lookupUser(id: UserId): string {
  return "user record for " + id
}

const order: OrderId = "order-991"
console.log(lookupUser(order))
EOF

$ tsc --noEmit mixup.ts

$ echo "exit $?"
exit 0
```

`tsc` is silent and exits `0`. The call `lookupUser(order)` — passing an `OrderId` where a `UserId` is required — type-checks without a murmur, because `UserId` and `OrderId` are both just `string`, and a `string` is assignable to a `string`. The aliases documented intent to the *reader* but gave the *compiler* nothing to enforce. Run it and the wrong data flows straight through:

```console runnable
$ node mixup.ts
user record for order-991
```

The program cheerfully looks up a "user" by an order id. In a real system that is a wrong database query, a leaked record, or a crash three layers down — and nothing warned you. This is the gap: structural typing cannot distinguish values that share a representation but not a meaning.

```quiz
id: wnt-alias
question: "What does `type UserId = string` create?"
options:
  - text: "A second name for the type `string`, interchangeable with it everywhere"
    correct: true
  - "A new, distinct type that `string` values cannot be assigned to"
  - "A runtime wrapper object around the string"
  - "A subtype of `string` that the compiler tracks separately"
explain: "A type alias names an existing type. `UserId` and `string` are the same type to the compiler, so any string fits a `UserId` and vice versa. The alias aids reading; it does not create a distinct type."
```

## The same trap with units

It is not only ids. Any two quantities that share a primitive are vulnerable. Here distance and time are both `number`, so the compiler lets a length stand in for a duration:

```console runnable
$ cat > units.ts <<'EOF'
type Meters = number
type Seconds = number

function distanceSoFar(speed: number, elapsed: Seconds): Meters {
  return speed * elapsed
}

const height: Meters = 100
console.log(distanceSoFar(9, height))
EOF

$ tsc --noEmit units.ts

$ echo "exit $?"
exit 0
```

Clean again. `distanceSoFar(9, height)` passes a `Meters` as the `Seconds` argument — a meaningless computation — and the compiler sees two `number`s and approves. Run it:

```console runnable
$ node units.ts
900
```

`900` of something. The famous real-world version of this is the 1999 Mars Climate Orbiter, lost because one component produced pound-seconds and another consumed newton-seconds — both plain numbers to the software. Structural typing gives you no wall between units that happen to share a representation.

## What nominal typing would do

A **nominal** type system — Java, C#, Rust for its named types — decides compatibility by *identity*, not shape. A `UserId` there is assignable only to a `UserId`, because it was declared with that name; an `OrderId`, however identical its contents, is a different type and the swap is a compile error. That identity is exactly what would have caught both bugs above.

TypeScript does not offer nominal types directly — the structural rule is deep in the language and, for the common case, correct and convenient. What it offers instead is enough machinery to *simulate* a nominal type when you need one: attach a tag to a shape that nothing else reproduces by accident, so two "strings" stop being interchangeable. That technique is **branding**, and building it up — with intersections, then unique symbols, then validating constructors, then opaque modules — is the rest of this module. The module [[assignability-and-variance]] is the full account of the structural rule this lesson works against.

```quiz
id: wnt-nominal
question: "What distinguishes a nominal type system from TypeScript's structural one?"
options:
  - text: "A nominal system decides compatibility by a type's declared identity; a structural system decides by shape"
    correct: true
  - "A nominal system has no type aliases"
  - "A structural system checks types at runtime"
  - "A nominal system allows any value to be assigned to any type"
explain: "Nominal typing ties compatibility to the name a value was declared with, so two identically-shaped types are still distinct. Structural typing — TypeScript's rule — compares shapes and ignores names."
```

```mistakes
- **Reading a type alias as a new type.** `type UserId = string` is a label on `string`, not a distinct type. Every string is a `UserId` and every `UserId` is a string.
- **Trusting aliases to prevent mix-ups.** Aliases document intent for humans; the compiler still treats `UserId` and `OrderId` as the same `string`. Only a brand makes them differ.
- **Assuming numbers are safer than strings.** Units are the classic structural bug — meters, seconds, dollars, cents are all `number` and freely interchange. The risk is identical.
- **Expecting `--strict` to catch it.** Strictness tightens null handling and inference; it does nothing about two aliases of the same primitive. This gap is structural typing working as designed.
```

## Practice

```task
id: wnt-watch-it-pass
title: Watch a wrong id type-check
goal: |
  Work in `~/lab/branded-and-nominal-types/why`. Write `swap.ts` with two aliases `type AccountId = string` and `type SessionId = string`, a function `closeAccount(id: AccountId): string` that returns `"closed " + id`, a `const session: SessionId = "sess-7"`, and a call `console.log(closeAccount(session))` that passes the session id into the account function.

  Confirm the file type-checks with a bare `tsc --noEmit` (the wrong id is accepted), then run it. The output must be exactly:

  ```
  closed sess-7
  ```
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/why
hints:
  - 'Both aliases are just `string`, so no error is expected.'
  - 'Pass the `SessionId` value straight into `closeAccount`.'
  - 'Print with `console.log(closeAccount(session))`.'
checks:
  - name: The mismatched id type-checks cleanly
    run: cd /home/learner/lab/branded-and-nominal-types/why && tsc --noEmit swap.ts && echo clean
    expect: clean
  - name: Running it passes the session id through the account function
    run: cd /home/learner/lab/branded-and-nominal-types/why && node swap.ts
    expect: 'closed sess-7'
solution: |
  cd ~/lab/branded-and-nominal-types/why
  cat > swap.ts <<'EOF'
  type AccountId = string
  type SessionId = string

  function closeAccount(id: AccountId): string {
    return "closed " + id
  }

  const session: SessionId = "sess-7"
  console.log(closeAccount(session))
  EOF
  node swap.ts
```

```task
id: wnt-units
title: Mix up two numeric units
goal: |
  Still in `~/lab/branded-and-nominal-types/why`, write `temp.ts` with `type Celsius = number` and `type Fahrenheit = number`, a function `isFreezing(t: Celsius): boolean` returning `t <= 0`, a `const reading: Fahrenheit = 50`, and `console.log(isFreezing(reading))`. The Fahrenheit value `50` (a mild day) is passed where Celsius is wanted.

  Confirm it compiles with `tsc --noEmit`, then run it — the wrong-unit value makes it print:

  ```
  false
  ```
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/why
hints:
  - 'Both unit aliases are `number`, so the swap compiles.'
  - '`50` as Celsius is above freezing, so `isFreezing` returns `false` — but it was really Fahrenheit.'
  - 'Return `t <= 0` from `isFreezing`.'
checks:
  - name: The wrong-unit call type-checks
    run: cd /home/learner/lab/branded-and-nominal-types/why && tsc --noEmit temp.ts && echo clean
    expect: clean
  - name: Running it shows the silent unit bug
    run: cd /home/learner/lab/branded-and-nominal-types/why && node temp.ts
    expect: 'false'
solution: |
  cd ~/lab/branded-and-nominal-types/why
  cat > temp.ts <<'EOF'
  type Celsius = number
  type Fahrenheit = number

  function isFreezing(t: Celsius): boolean {
    return t <= 0
  }

  const reading: Fahrenheit = 50
  console.log(isFreezing(reading))
  EOF
  node temp.ts
```
