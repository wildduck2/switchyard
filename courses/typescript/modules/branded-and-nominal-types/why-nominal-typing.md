---
id: why-nominal-typing
title: "Why nominal typing"
summary: "Structural typing treats two types with the same members as the same type, and most of the time that is what you want. Two values can share a primitive type and still mean different things, such as a user id and an order id, which are both `string`. The compiler sees no difference between them and accepts a swap. This lesson shows a bug that type-checks because a type alias is only a second name for a type. It shows the same mix-up with numeric units and describes what a nominal type system would do instead, which the rest of this module builds by hand."
minutes: 22
objectives:
  - "Explain that a type alias is a second name for a type, not a new type"
  - "See two aliases of `string` accept each other's values with no error"
  - "See the same mix-up with numeric units such as meters and seconds"
  - "State what nominal typing would catch that structural typing does not"
  - "Explain why `strict` does not catch a swap between two aliases"
sources:
  - title: "TypeScript Handbook: Type Compatibility"
    url: https://www.typescriptlang.org/docs/handbook/type-compatibility.html
  - title: "TypeScript Handbook: TypeScript for Java/C# Programmers"
    url: https://www.typescriptlang.org/docs/handbook/typescript-in-5-minutes-oop.html
resources:
  - title: "TypeScript Handbook: Everyday Types (type aliases)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#type-aliases
    kind: docs
    note: "The handbook section on type aliases. It says that an alias is only a name for a type and cannot create a distinct version of it, which is the fact that this whole lesson rests on."
  - title: "Wikipedia: Nominal type system"
    url: https://en.wikipedia.org/wiki/Nominal_type_system
    kind: reference
    note: "Background on nominal and structural typing across languages. TypeScript is structural, and Java and C# are nominal, as is Rust for its structs and enums. The rest of this module works around that difference."
---

## A type alias is a label, not a new type

You have seen `type` give a name to a type:

```ts
type UserId = string
```

It is easy to read that line as "`UserId` is a new kind of string", but it is not. A *type alias* is a second name for an existing type, and the name and the type are interchangeable everywhere. `UserId` is `string`, and the alias only makes the code easier to read. TypeScript's assignability is structural. Two types are compatible when their members match, and the names that they were declared with play no part. To the compiler, two aliases of `string` are the same type.

Most of the time that is what you want. It also means that the compiler cannot tell a `UserId` from any other string, including strings that mean something else and must never be mixed up with it.

## A wrong id that type-checks

The file below has two ids. Both are strings, and each one gets its own alias that says what it holds. The function `lookupUser` takes a user id, and the last line passes it an order id instead:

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

`tsc` prints nothing, and `echo` shows its exit status, `0`. The call `lookupUser(order)` passes an `OrderId` where a `UserId` is required, and it type-checks, because `UserId` and `OrderId` are both `string`, and a `string` is assignable to a `string`. The aliases tell a reader what each value holds, but they give the compiler nothing to check. Run the file, and the order id goes through:

```console runnable
$ node mixup.ts
user record for order-991
```

The program looks up a user by an order id. In a real system, that could be a query for the wrong record, a record shown to the wrong person or a crash far from the call, and nothing warned you. This is the gap that the module is about. Structural typing cannot tell apart two values that are stored the same way but mean different things.

```quiz
id: wnt-alias
question: "What does `type UserId = string` create?"
options:
  - text: "A second name for the type `string`, so the two are interchangeable everywhere"
    correct: true
  - "A new type that `string` values cannot be assigned to, because each alias is a separate type"
  - "A wrapper object around the string, because an alias exists at runtime"
  - "A subtype of `string` that the compiler tracks separately, because the alias narrows the type"
explain: "A type alias names an existing type. To the compiler, `UserId` and `string` are the same type, so any string fits a `UserId`, and a `UserId` fits anywhere that a `string` does. The alias helps a reader, but it does not create a new type."
```

## The same mix-up with units

The problem is not limited to ids. Any two quantities that share a primitive type can be swapped. In the next file, distance and time are both `number`, so the compiler lets a length stand in for a duration:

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

`tsc` accepts this file too. `distanceSoFar(9, height)` passes a `Meters` value as the `Seconds` argument, which makes no sense, but the compiler sees two `number` types and accepts the call. Run it:

```console runnable
$ node units.ts
900
```

The output is `900`, which is 9 times 100, a speed multiplied by a height. The number means nothing, and nothing says so. A well-known real case is the Mars Climate Orbiter, which NASA lost in 1999. One piece of ground software wrote thruster data in pound-force seconds, and the navigation software read the same numbers as newton-seconds. To both programs, the values were plain numbers. Structural typing gives you no protection between units that are stored the same way.

## What nominal typing would do

A *nominal* type system decides compatibility by the declared name of a type, not by its members. Java and C# work this way, and so does Rust for its structs and enums. In such a system, a value declared as a `UserId` is assignable only to a `UserId`. An `OrderId` with the same contents is a different type, and passing it where a `UserId` is required is a compile error. That rule would have caught both bugs above.

TypeScript has no nominal types of its own. The structural rule runs through the whole language, and for most code it is the right rule. What TypeScript does offer is enough to imitate a nominal type when you need one. You attach a tag to a type, a tag that no other value has by accident, so that two kinds of string are no longer interchangeable. That technique is called *branding*. The rest of this module builds it up in steps, first with intersections, then with unique symbols, then with constructors that validate their input and finally with opaque types that hide the brand inside a module. [[assignability-and-variance]] covers the structural rule in full.

```quiz
id: wnt-nominal
question: "What distinguishes a nominal type system from TypeScript's structural one?"
options:
  - text: "A nominal system compares the declared names of two types, and a structural system compares their members"
    correct: true
  - "A nominal system has no type aliases, because every name it declares is a new type"
  - "A structural system checks types at runtime, because members can only be compared on real values"
  - "A nominal system allows any value to be assigned to any type, because it ignores members"
explain: "Nominal typing ties compatibility to the name that a type was declared with, so two types with the same members are still different types. Structural typing, which is the TypeScript rule, compares members and ignores names."
```

```mistakes
- **Reading a type alias as a new type.** `type UserId = string` is a second name for `string`, not a new type. Every string is a `UserId`, and every `UserId` is a string.
- **Trusting aliases to prevent mix-ups.** Aliases tell a reader what a value holds, but the compiler still treats `UserId` and `OrderId` as the same `string`. Only a brand makes them different types.
- **Assuming numbers are safer than strings.** Units are a common case of this bug. Meters, seconds, dollars and cents are all `number`, and the compiler lets you swap any of them for another. The risk is the same as with ids.
- **Expecting `strict` to catch it.** `strict` turns on checks such as `strictNullChecks` and `noImplicitAny`, and none of them compares the names of aliases. No option makes two aliases of the same primitive different types, because this is structural typing working as designed.
```

## Practice

```task
id: wnt-watch-it-pass
title: Watch a wrong id type-check
goal: |
  Work in `~/lab/branded-and-nominal-types/why`. Write `swap.ts` with two aliases, `type AccountId = string` and `type SessionId = string`, a function `closeAccount(id: AccountId): string` that returns `"closed " + id`, a constant `const session: SessionId = "sess-7"` and a call `console.log(closeAccount(session))` that passes the session id to the account function.

  The file must type-check with `tsc --noEmit`, which shows that the compiler accepts the wrong id, and the output must be exactly:

  ```
  closed sess-7
  ```
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/why
hints:
  - 'Both aliases are `string`, so `tsc` reports no error.'
  - 'Pass the `SessionId` value to `closeAccount` directly.'
  - 'Print with `console.log(closeAccount(session))`.'
checks:
  - name: The wrong id type-checks
    run: cd /home/learner/lab/branded-and-nominal-types/why && tsc --noEmit swap.ts && echo clean
    expect: clean
  - name: Running it passes the session id to the account function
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
  Work in `~/lab/branded-and-nominal-types/why`. Write `temp.ts` with two aliases, `type Celsius = number` and `type Fahrenheit = number`, a function `isFreezing(t: Celsius): boolean` that returns `t <= 0`, a constant `const reading: Fahrenheit = 30` and a call `console.log(isFreezing(reading))`. The call passes a Fahrenheit reading where a Celsius value is required. 30 degrees Fahrenheit is below the freezing point of water, which is 32 degrees Fahrenheit, so the right answer would be `true`.

  The file must type-check with `tsc --noEmit`, and the output must be exactly the wrong answer:

  ```
  false
  ```
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/why
hints:
  - 'Both unit aliases are `number`, so the swap compiles.'
  - '`isFreezing` reads `30` as 30 degrees Celsius, which is above `0`, so it returns `false`, although the reading was in Fahrenheit.'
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

  const reading: Fahrenheit = 30
  console.log(isFreezing(reading))
  EOF
  node temp.ts
```
