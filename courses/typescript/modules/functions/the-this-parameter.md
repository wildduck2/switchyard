---
id: the-this-parameter
title: The this parameter
summary: "Inside a regular function, `this` depends entirely on how the function is called, not where it was written — and that is a famous source of bugs. TypeScript lets you pin it down by declaring a fake first parameter named `this`, with a type: `function f(this: Counter) { ... }`. It is not a real argument — it vanishes at runtime and the caller never passes it — but it tells the compiler what `this` must be, so a call that would leave `this` wrong is caught. This lesson declares a `this` parameter, calls the function correctly with `.call`, and reads the error when `this` would be unbound. It also meets the typed replacement for the old untyped `arguments` object."
minutes: 25
objectives:
  - "Explain that `this` in a regular function is set by the call, not the definition"
  - "Declare a typed `this` parameter as a fake first parameter"
  - "Call a function with an explicit `this` using `.call`"
  - "Read the error when `this` would be the wrong type or unbound"
  - "Prefer a typed rest parameter over the untyped `arguments` object"
sources:
  - title: "TypeScript Handbook: Declaring this in a Function"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#declaring-this-in-a-function
  - title: "MDN: this"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/this
  - title: "MDN: Function.prototype.call()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Function/call
resources:
  - title: "MDN: The arguments object"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Functions/arguments
    kind: reference
    note: "The untyped, array-like object this lesson tells you to stop using. A rest parameter replaces it with a real typed array."
  - title: "TypeScript: noImplicitThis"
    url: https://www.typescriptlang.org/tsconfig/#noImplicitThis
    kind: docs
    note: "The strict-mode flag that makes an untyped `this` an error, which is why declaring a `this` parameter matters. On by default under `strict`."
---

## this is set by the call

In a regular `function`, `this` is not fixed when you write the function — it is decided when the function is *called*, by how it is called. Call it as `obj.method()` and `this` is `obj`; call the same function bare and `this` is `undefined` (in strict mode) or the global object. This dynamic binding is behind a whole category of JavaScript bugs, and it is why the module [[this-prototypes-and-mixins]] exists. TypeScript's contribution is to let you *declare* what `this` is supposed to be, so the compiler can check it.

You do that with a special first parameter named `this`, carrying a type. It is a compile-time fiction: it is not a real argument, the caller never passes it, and it disappears when the types are erased.

```console runnable
$ mkdir -p ~/lab/functions/thisparam

$ cd ~/lab/functions/thisparam

$ cat > this_ok.ts <<'EOF'
interface Counter {
  count: number
}
function increment(this: Counter): void {
  this.count++
}
const c: Counter = { count: 0 }
increment.call(c)
console.log(c.count)
EOF

$ node this_ok.ts
1
```

`increment` declares `this: Counter`, so inside it `this.count` is known to be a number. The call `increment.call(c)` uses `.call`, whose first argument becomes `this` — so `this` is `c`, `c.count` goes from `0` to `1`, and the log prints `1`. The `this` parameter is not counted as a real parameter: `increment` takes *zero* ordinary arguments, even though its signature begins `(this: Counter)`.

## Catching an unbound this

The point of declaring `this` is the check it buys you. Call the function in a way that would leave `this` wrong, and the compiler stops you:

```console runnable
$ cat > this_bad.ts <<'EOF'
interface Counter {
  count: number
}
function increment(this: Counter): void {
  this.count++
}
increment()
EOF

$ tsc --noEmit this_bad.ts
this_bad.ts(7,1): error TS2684: The 'this' context of type 'void' is not assignable to method's 'this' of type 'Counter'.
```

Calling `increment()` bare would make `this` undefined at runtime — `this.count++` would throw. The declared `this: Counter` lets the compiler see this coming: `TS2684` says the `this` you would actually get (`void`, meaning "no bound `this`") is not a `Counter`. Without the `this` parameter, under `strict` this would instead be an implicit-`this` error from `noImplicitThis`; *with* it, the message is precise about what `this` was expected to be.

```quiz
id: tp-this-binding
question: "What does a `this` parameter — `function f(this: Counter)` — do?"
options:
  - text: "It declares the type `this` must have, for the compiler to check the call; it is not a real argument and is erased at runtime"
    correct: true
  - "It adds a required first argument the caller must pass"
  - "It permanently binds `this` to a Counter at runtime"
  - "It is the same as an arrow function's `this`"
explain: "A `this` parameter is a compile-time annotation. It tells the compiler what `this` should be so a mis-call is caught, but it is not passed by the caller and emits no runtime code. Binding `this` at runtime is what `.call`, `.bind` and arrow functions do."
```

## arguments, and why a rest parameter is better

Old JavaScript used a magic object called `arguments` inside every regular function — an array-*like* list of everything passed, even parameters you never declared. It still works, but TypeScript treats it as a relic, because it is not a real array and is awkward to type. Worse, if you declare no parameters and read `arguments`, the compiler does not know the function takes any arguments at all:

```console runnable
$ cat > args.ts <<'EOF'
function legacySum() {
  let total = 0
  for (let i = 0; i < arguments.length; i++) {
    total += arguments[i]
  }
  return total
}
console.log(legacySum(1, 2, 3))
EOF

$ node args.ts
6
```

At runtime this works — `arguments` holds `1, 2, 3`, so the sum is `6`. But ask the compiler to check it and the mismatch surfaces:

```console runnable
$ tsc --noEmit args.ts
args.ts(8,23): error TS2554: Expected 0 arguments, but got 3.
```

`TS2554` is right: `legacySum` *declares* zero parameters, so `legacySum(1, 2, 3)` passes three arguments too many as far as the signature is concerned — even though `arguments` reads them at runtime. The signature and the real call disagree. The fix is the rest parameter you met earlier: `function sum(...nums: number[])` declares the arguments properly, types each element, and gives you a real array. Reach for `...args`, never `arguments`.

```mistakes
- **Thinking a `this` parameter is a real argument.** It is not passed by the caller and does not count toward the parameter count. `increment.call(c)` passes zero ordinary arguments.
- **Calling a `this`-typed function bare.** `increment()` is a TS2684 error — and a runtime crash — because `this` would be unbound. Use `.call`, `.bind`, or call it as a method.
- **Reaching for `arguments`.** It is untyped, array-like-not-array, and disagrees with a zero-parameter signature (TS2554). Use a rest parameter `...args: T[]`.
- **Expecting an arrow function to take a `this` parameter.** Arrows have no `this` of their own — they close over the surrounding `this` — so a `this` parameter is meaningless on one. Declare `this` only on a regular `function`.
```

## Practice

```task
id: tp-this-parameter
title: Count with a typed this
goal: |
  Work in `~/lab/functions/thisparam`. Write `tick.ts` with an interface `Tally` that has a `count: number`, and a function `tick(this: Tally): void` that increments `this.count`. Make a `Tally` starting at `0`, call `tick` twice with `.call`, and print the count:

  ```
  2
  ```
setup: |
  mkdir -p /home/learner/lab/functions/thisparam
hints:
  - 'Declare the `this` parameter: `function tick(this: Tally): void`.'
  - 'Call it with `.call`: `tick.call(t)` — the first `.call` argument becomes `this`.'
  - 'Call it twice, then `console.log(t.count)`.'
checks:
  - name: Two ticks count to two
    run: cd /home/learner/lab/functions/thisparam && node tick.ts
    expect: '2'
  - name: The function declares a this parameter
    run: cd /home/learner/lab/functions/thisparam && grep -Eq 'this. Tally' tick.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/functions/thisparam
  cat > tick.ts <<'EOF'
  interface Tally {
    count: number
  }
  function tick(this: Tally): void {
    this.count++
  }
  const t: Tally = { count: 0 }
  tick.call(t)
  tick.call(t)
  console.log(t.count)
  EOF
  node tick.ts
```
