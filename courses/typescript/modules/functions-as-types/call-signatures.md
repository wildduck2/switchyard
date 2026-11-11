---
id: call-signatures
title: Call signatures
summary: "The arrow syntax `(a: number) => number` is the quick way to write a function type, but it describes a value that is *only* callable — it cannot also carry a property. When you need a value that is both callable and has fields, like a function with a `.level` setting, you write a **call signature** inside an object type: `{ (msg: string): void; level: string }`. This lesson writes a call signature, builds the callable object that satisfies it, reads the type the compiler emits, and shows why the arrow form cannot do the same job."
minutes: 22
objectives:
  - "Write a call signature `(params): return` inside an object type"
  - "Explain why an arrow function type cannot carry a property"
  - "Build a value that is both callable and has fields (a hybrid type)"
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
    note: "A call signature lives inside an object type, so the object-type rules — optional members, readonly, excess-property checks — all apply to the callable object around it."
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
    kind: reference
    note: "The chapter this module expands. Call signatures, construct signatures and overloads all appear here first; the later lessons give each one room."
---

## The arrow form describes a value that is only callable

You already know the quick way to write a function type, the arrow form: `(a: number, b: number) => number`. It names the parameters and the return type, and any function of that shape fits it. It is exactly right for a plain function value.

But a function in JavaScript is also an object — it can hold properties. A real function value might be callable *and* carry a flag, a counter, a cache. The arrow form cannot describe that, because it only says the value is callable. Try to add a property to a value typed with the arrow form and the compiler stops you:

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

`TS2339` is the "property does not exist" error. The type `Logger` says `log` is a function taking a string and returning nothing — and *nothing else*. There is no `level` in that type, so assigning `log.level` is rejected. The arrow form has no room to declare a property alongside the call.

## A call signature puts the call inside an object type

The fix is to describe the value as what it really is: an object that happens to be callable. You write the callable part as a **call signature** — a parameter list and a return type, with no function name, sitting inside an object type next to the ordinary members:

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

Read the type aloud: a `Logger` is an object you can **call** with a string (returning `void`) and which also has a `level` string. The line `(msg: string): void` is the call signature — it looks like a method with its name removed. The compiler keeps it exactly as written in the declaration file. An object type can hold a call signature and any number of regular properties side by side; a value of that type is both callable and a bag of fields. This combination is often called a **hybrid type**.

```quiz
id: cs-why-object-form
question: "Why can't the arrow type `(msg: string) => void` describe a value that is callable *and* has a `level` property?"
options:
  - text: "The arrow form only expresses that the value is callable; there is no place in it to declare an extra property"
    correct: true
  - "Arrow types are always `any`"
  - "Functions cannot have properties in JavaScript"
  - "You must use an interface, never a type alias"
explain: "The arrow form is shorthand for a single call signature and nothing else. To attach properties you move the call into an object type, where it becomes a call signature alongside the other members. (Functions absolutely can hold properties at runtime — that is why the object form exists.)"
```

## Building the callable object

A type is only half the story. To make a value that satisfies a hybrid type, you create the function and then attach its properties. Here is a counter: you call it to add a step, read `.count` to see the total, and call `.reset()` to zero it.

```console runnable
$ cat > counter.ts <<'EOF'
type Counter = {
  (step: number): number
  count: number
  reset(): void
}
function makeCounter(): Counter {
  const c = ((step: number) => (c.count += step)) as Counter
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

`Counter` declares three things: a call signature `(step: number): number`, a `count` property, and a `reset` method. Inside `makeCounter`, the arrow function is the callable part; the `as Counter` assertion is needed for one line only, because the moment the arrow is created it does not yet have `count` or `reset`, so the compiler would otherwise object that the object is incomplete. Right after, you add `count` and `reset`, finishing the shape. Then calling `tick(3)` runs the call signature and returns `3`; `tick(4)` brings the running total to `7`; `tick.count` reads the property, `7`; `tick.reset()` runs the method; and `tick.count` is `0` again. One value, called like a function and read like an object.

## Which form to reach for

Most of the time you want the arrow form — it is shorter and reads better for a plain function or callback. Use the object-with-call-signature form only when the value genuinely needs properties next to the call. The two are not rivals: the arrow `(a: number) => number` is just the compact spelling of an object type with a single call signature and nothing else. When a second member appears, promote it to the object form.

```mistakes
- **Reaching for the object form for a plain function.** If the value has no extra properties, `(a: number) => number` is clearer than `{ (a: number): number }`. Save the object form for hybrids.
- **Writing `=>` inside a call signature.** Inside an object type the call signature uses a colon before the return type — `(msg: string): void`, not `(msg: string) => void`. The arrow belongs to the standalone form.
- **Forgetting the call signature is nameless.** A call signature has no method name — `(msg: string): void`. The moment you add a name it becomes an ordinary method, which is called as `obj.name(...)`, not `obj(...)`.
- **Expecting to attach a property to the arrow form.** `log.level = ...` on an arrow-typed value is a TS2339 error. Model the value with a call signature in an object type from the start.
```

## Practice

```task
id: cs-callable-counter
title: Build a callable object with a property
goal: |
  Work in `~/lab/functions-as-types/callsig`. Write `tally.ts` with a type `Tally` that is an object with a call signature taking a `number` and returning a `number`, plus a `total: number` property. Build a value `add` of that type whose call adds the step to a running `total` and returns the new total, starting from `0`.

  Call it twice and print the total:

  ```
  5
  12
  12
  ```
setup: |
  mkdir -p /home/learner/lab/functions-as-types/callsig
hints:
  - 'The type is an object: `type Tally = { (step: number): number; total: number }`.'
  - 'Attach the property after creating the arrow: build with `const add = (...) as Tally`, then set `add.total = 0`.'
  - 'Each call does `add.total += step` and returns `add.total`.'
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
  const add = ((step: number) => (add.total += step)) as Tally
  add.total = 0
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
  Still in `~/lab/functions-as-types/callsig`, write `reject.ts` that declares `type Notify = (msg: string) => void`, assigns a matching arrow function to a `const send: Notify`, then tries to set `send.channel = "email"`. Confirm the compiler rejects the property with `tsc --noEmit reject.ts`.

  The point is to see `TS2339` — the arrow form has no place for a property.
setup: |
  mkdir -p /home/learner/lab/functions-as-types/callsig
hints:
  - 'Use the arrow form on purpose: `type Notify = (msg: string) => void`.'
  - 'Assign `const send: Notify = (msg) => console.log(msg)`.'
  - 'The failing line is `send.channel = "email"`; the error is TS2339.'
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
