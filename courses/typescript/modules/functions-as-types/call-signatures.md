---
id: call-signatures
title: Call signatures
summary: "The arrow syntax `(a: number) => number` is the quick way to write a function type, but it describes a value that is only callable and cannot also carry a property. When you need a value that is both callable and has fields, such as a function with a `.level` setting, you write a call signature inside an object type, as in `{ (msg: string): void; level: string }`. This lesson writes a call signature, builds a callable object that satisfies it without an assertion, reads the type the compiler emits and shows why the arrow form cannot do the same job."
minutes: 22
objectives:
  - "Write a call signature `(params): return` inside an object type"
  - "Explain why an arrow function type cannot carry a property"
  - "Build a value that is both callable and has fields, a hybrid type"
  - "Read the call-signature type the compiler emits in a declaration file"
  - "Choose the arrow form for a plain function and the object form for a callable with properties"
sources:
  - title: "TypeScript Handbook: Call Signatures"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#call-signatures
  - title: "TypeScript Handbook: Function Type Expressions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#function-type-expressions
  - title: "MDN: Functions are objects"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Function
resources:
  - title: "TypeScript Handbook: Object Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
    kind: docs
    note: "A call signature lives inside an object type, so the object type rules, such as optional members, readonly and excess-property checks, all apply to the callable object around it."
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
    kind: reference
    note: "The chapter this module expands. Call signatures, construct signatures and overloads all appear here first, and the later lessons give each one more room."
---

## The arrow form describes a value that is only callable

You already know the quick way to write a function type, the arrow form `(a: number, b: number) => number`. It names the parameters and the return type, and any function of that shape fits it. It is the right tool for a plain function value.

A function in JavaScript is also an object, so it can hold properties. A real function value might be callable and also carry a flag, a counter or a cache. The arrow form cannot describe that, because it only says the value is callable. Try to add a property to a value typed with the arrow form and the compiler stops you:

```console runnable
$ mkdir -p ~/lab/functions-as-types/callsig

$ cd ~/lab/functions-as-types/callsig

$ cat > arrowprop.ts <<'EOF'
type Logger = (msg: string) => void
const log: Logger = (msg) => console.log(msg)
log.level = "debug"
EOF

$ tsc --noEmit arrowprop.ts
arrowprop.ts(3,5): error TS2339: Property 'level' does not exist on type 'Logger'.
```

`TS2339` is the "property does not exist" error. The type `Logger` says `log` is a function that takes a string and returns nothing, and it says nothing else. There is no `level` in that type, so assigning `log.level` is rejected. The arrow form has no room to declare a property next to the call.

## A call signature puts the call inside an object type

The fix is to describe the value as what it is, an object that can also be called. You write the callable part as a *call signature*, a parameter list and a return type with no function name, inside an object type next to the ordinary members:

```console runnable
$ cat > hybrid.ts <<'EOF'
type Logger = {
  (msg: string): void
  level: string
}
EOF

$ tsc --declaration --emitDeclarationOnly hybrid.ts

$ cat hybrid.d.ts
type Logger = {
    (msg: string): void;
    level: string;
};
```

Read the type aloud. A `Logger` is an object you can call with a string, returning `void`, and it also has a `level` string. The line `(msg: string): void` is the call signature, and it looks like a method with its name removed. The compiler keeps it as written in the declaration file. An object type can hold a call signature and any number of regular properties side by side, and a value of that type is both callable and a set of fields. This combination is often called a *hybrid type*.

```quiz
id: cs-why-object-form
question: "Why can't the arrow type `(msg: string) => void` describe a value that is callable and also has a `level` property?"
options:
  - text: "Because the arrow form only says the value is callable, and it has no place to declare an extra property"
    correct: true
  - "Because an arrow type is always `any`"
  - "Because a JavaScript function cannot hold properties"
  - "Because a callable type must be an interface, never a type alias"
explain: "The arrow form is shorthand for a single call signature and nothing else. To attach properties, you move the call into an object type, where it becomes a call signature next to the other members. Functions can hold properties at runtime, which is why the object form exists."
```

## Building the callable object

A type is only half the work. To make a value that satisfies a hybrid type, you create the function and then attach its properties. Here is a counter. You call it to add a step, read `.count` to see the total and call `.reset()` to set it back to zero.

```console runnable
$ cat > counter.ts <<'EOF'
type Counter = {
  (step: number): number
  count: number
  reset(): void
}
function makeCounter(): Counter {
  const c = (step: number) => (c.count += step)
  c.count = 0
  c.reset = () => { c.count = 0 }
  return c
}
const tick = makeCounter()
console.log(tick(3))
console.log(tick(4))
console.log(tick.count)
tick.reset()
console.log(tick.count)
EOF

$ node counter.ts
3
7
7
0
```

`Counter` declares three things, a call signature `(step: number): number`, a `count` property and a `reset` method. Inside `makeCounter`, the arrow function is the callable part. TypeScript tracks properties that you assign to a function in the scope where it is declared. After `c.count = 0` and `c.reset = ...`, the type of `c` has the call signature, `count` and `reset`, so `return c` satisfies `Counter`. This works for a function declaration and for a `const` without a type annotation. It does not work for a `let`, or for a `const` with an annotation, whose type is fixed. That is why `level` was rejected in `arrowprop.ts`, where `log` was annotated as `Logger`.

Calling `tick(3)` runs the call signature and returns `3`, and `tick(4)` brings the running total to `7`. `tick.count` reads the property, `7`. `tick.reset()` runs the method, and `tick.count` is `0` again. One value is called like a function and read like an object.

The tracking also checks your work. Leave out the `reset` assignment, and the returned value no longer matches `Counter`:

```console runnable
$ cat > forgot.ts <<'EOF'
type Counter = {
  (step: number): number
  count: number
  reset(): void
}
function makeCounter(): Counter {
  const c = (step: number) => (c.count += step)
  c.count = 0
  return c
}
EOF

$ tsc --noEmit forgot.ts
forgot.ts(9,3): error TS2741: Property 'reset' is missing in type '{ (step: number): number; count: number; }' but required in type 'Counter'.
```

`TS2741` names the missing `reset`. You will also see this pattern written with an assertion, `const c = ((step: number) => (c.count += step)) as Counter`. That compiles, but `as` tells the compiler to trust you, so it stops checking that every member was added. Leave out `reset` in that version and `tsc` reports nothing, and the program fails only when it runs:

```console runnable
$ cat > forgot-as.ts <<'EOF'
type Counter = {
  (step: number): number
  count: number
  reset(): void
}
function makeCounter(): Counter {
  const c = ((step: number) => (c.count += step)) as Counter
  c.count = 0
  return c
}
const tick = makeCounter()
tick.reset()
EOF

$ tsc --noEmit forgot-as.ts

$ node forgot-as.ts
```
```text
TypeError: tick.reset is not a function
```

Prefer the version without the assertion, so the compiler keeps checking the whole shape.

## Which form to use

Most of the time you want the arrow form, because it is shorter and reads better for a plain function or callback. Use the object form with a call signature only when the value needs properties next to the call. The two forms describe the same thing. The arrow `(a: number) => number` is the compact spelling of an object type with a single call signature, `{ (a: number): number }`. When a second member appears, move to the object form.

```mistakes
- **Using the object form for a plain function.** If the value has no extra properties, `(a: number) => number` is clearer than `{ (a: number): number }`. Save the object form for hybrids.
- **Writing `=>` inside a call signature.** Inside an object type, the call signature puts a colon before the return type, as in `(msg: string): void`. The arrow belongs to the standalone form.
- **Forgetting that a call signature has no name.** A call signature is only `(msg: string): void`. Add a name and it becomes an ordinary method, called as `obj.name(...)` instead of `obj(...)`.
- **Expecting to attach a property to the arrow form.** `log.level = ...` on a value annotated with an arrow type is a `TS2339` error. Model the value with a call signature in an object type from the start.
- **Building a hybrid with `as`.** An assertion such as `(...) as Counter` stops the compiler from checking that every member was added, so a missing member fails only at runtime. Assign the members to a `const` function and return it, and the compiler checks the whole shape.
```

## Practice

```task
id: cs-callable-counter
title: Build a callable object with a property
goal: |
  Work in `~/lab/functions-as-types/callsig`. Write `tally.ts` with a type `Tally` that is an object with a call signature taking a `number` and returning a `number`, plus a `total: number` property. Build a value `add` of that type with a function that returns `Tally`, the way `makeCounter` does. Its call adds the step to a running `total`, which starts at `0`, and returns the new total.

  Call it with `5` and then with `7`, printing each result, and then print `add.total`:

  ```
  5
  12
  12
  ```
setup: |
  mkdir -p /home/learner/lab/functions-as-types/callsig
hints:
  - 'The type is an object: `type Tally = { (step: number): number; total: number }`.'
  - 'Build it in a function that returns `Tally`. Inside, create the arrow as a `const`, set its `total` to `0` and return it.'
  - 'Each call does `t.total += step` on the arrow, here named `t`, which also returns the new total.'
checks:
  - name: The callable object tallies and exposes its total
    run: cd /home/learner/lab/functions-as-types/callsig && node tally.ts
    expect: |
      5
      12
      12
  - name: It declares a call signature in an object type
    run: cd /home/learner/lab/functions-as-types/callsig && grep -Eq 'step.*number' tally.ts && grep -q 'total' tally.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/functions-as-types/callsig
  cat > tally.ts <<'EOF'
  type Tally = {
    (step: number): number
    total: number
  }
  function makeTally(): Tally {
    const t = (step: number) => (t.total += step)
    t.total = 0
    return t
  }
  const add = makeTally()
  console.log(add(5))
  console.log(add(7))
  console.log(add.total)
  EOF
  node tally.ts
```

```task
id: cs-arrow-cannot-hold
title: Watch the arrow form reject a property
goal: |
  Still in `~/lab/functions-as-types/callsig`, write `reject.ts` that declares `type Notify = (msg: string) => void`, assigns a matching arrow function to a `const send: Notify` and then tries to set `send.channel = "email"`. Confirm the compiler rejects the property with `tsc --noEmit reject.ts`.

  You should see `TS2339`, because the arrow form has no place for a property.
setup: |
  mkdir -p /home/learner/lab/functions-as-types/callsig
hints:
  - 'Use the arrow form on purpose: `type Notify = (msg: string) => void`.'
  - 'Assign `const send: Notify = (msg) => console.log(msg)`.'
  - 'The failing line is `send.channel = "email"`, and the error is `TS2339`.'
checks:
  - name: The arrow-typed value rejects the extra property
    run: cd /home/learner/lab/functions-as-types/callsig && tsc --noEmit reject.ts 2>&1 | grep -q 'TS2339' && echo caught
    expect: caught
solution: |
  cd ~/lab/functions-as-types/callsig
  cat > reject.ts <<'EOF'
  type Notify = (msg: string) => void
  const send: Notify = (msg) => console.log(msg)
  send.channel = "email"
  EOF
  tsc --noEmit reject.ts
```
