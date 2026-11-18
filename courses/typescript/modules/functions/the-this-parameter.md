---
id: the-this-parameter
title: The this parameter
summary: "Inside a regular function, `this` depends on how the function is called, not where it was written, and that causes many bugs. TypeScript lets you declare what `this` must be with a first parameter named `this` that has a type, as in `function f(this: Counter) { ... }`. It is not a real argument. The caller never passes it and it is erased at runtime, but the compiler uses it to catch a call that would leave `this` wrong. This lesson declares a `this` parameter, calls the function with `.call`, and reads the error when `this` would be unbound. It also covers the typed replacement for the old `arguments` object."
minutes: 25
objectives:
  - "Explain that `this` in a regular function is set by the call, not the definition"
  - "Declare a typed `this` parameter as the first parameter"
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
    note: "The array-like object this lesson replaces with a rest parameter, which gives you a real typed array."
  - title: "TypeScript: noImplicitThis"
    url: https://www.typescriptlang.org/tsconfig/#noImplicitThis
    kind: docs
    note: "A flag in the `strict` family that makes an untyped `this` an error. It is why declaring a `this` parameter matters."
---

## this is set by the call

In a regular `function`, `this` is not fixed when you write the function. It is decided when the function is called, by how it is called. Call it as `obj.method()` and `this` is `obj`. Call the same function bare and `this` is `undefined` in strict mode, or the global object outside it. This dynamic binding causes a whole category of JavaScript bugs, and the [[this-prototypes-and-mixins]] module covers it in depth. What TypeScript adds is a way to declare what `this` is supposed to be, so the compiler can check it.

You do that with a first parameter named `this` that has a type. It exists only at compile time. It is not a real argument, the caller never passes it, and it disappears when the types are erased.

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

`increment` declares `this: Counter`, so inside it `this.count` is known to be a number. The call `increment.call(c)` uses `.call`, whose first argument becomes `this`. So `this` is `c`, `c.count` goes from `0` to `1`, and the log prints `1`. The `this` parameter does not count as a real parameter. `increment` takes zero ordinary arguments, even though its signature begins `(this: Counter)`.

## Catching an unbound this

Declaring `this` pays off at the call site. Call the function in a way that would leave `this` wrong, and the compiler stops you:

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

Calling `increment()` bare would leave `this` undefined at runtime, so `this.count++` would throw. The declared `this: Counter` lets the compiler catch that first. `TS2684` says the `this` you would get is `void`, meaning no bound `this`, and that is not a `Counter`. Without the `this` parameter, `strict` would report `TS2683` inside the function instead, because `this` would implicitly be `any`, which `noImplicitThis` forbids. With it, the error points at the call and names the `this` the function expects.

```quiz
id: tp-this-binding
question: "What does a `this` parameter (`function f(this: Counter)`) do?"
options:
  - text: "It tells the compiler what `this` must be, and it is erased before the code runs"
    correct: true
  - "It adds a first argument that every caller must pass before the others"
  - "It binds `this` to a `Counter` at runtime, the way `.bind` would"
  - "It makes `this` work as it does in an arrow function, taken from the surrounding code"
explain: "A `this` parameter is a compile-time annotation. It tells the compiler what `this` should be so a wrong call is caught, but the caller does not pass it and it emits no runtime code. At runtime, `this` is set by `.call` or `.bind`, or taken from the surrounding code by an arrow function."
```

## arguments, and why a rest parameter is better

Every regular function also has an object called `arguments`, an array-like list of everything the caller passed, including arguments for parameters you never declared. Older JavaScript used it to accept a variable number of arguments. It still works, but it is not a real array and it is awkward to type. And if you declare no parameters and read `arguments`, the compiler does not know the function takes any arguments at all:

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

At runtime this works. `arguments` holds `1, 2, 3`, so the sum is `6`. The compiler sees a problem, though:

```console runnable
$ tsc --noEmit args.ts
args.ts(8,23): error TS2554: Expected 0 arguments, but got 3.
```

`TS2554` is right. `legacySum` declares zero parameters, so as far as its signature is concerned, `legacySum(1, 2, 3)` passes three arguments too many, even though `arguments` reads them at runtime. The fix is the rest parameter you met earlier. `function sum(...nums: number[])` declares the arguments, types each element and gives you a real array. Use `...args`, not `arguments`.

```mistakes
- **Thinking a `this` parameter is a real argument.** The caller does not pass it, and it does not count as a parameter. `increment.call(c)` passes zero ordinary arguments.
- **Calling a `this`-typed function bare.** `increment()` is a `TS2684` error, and a runtime crash, because `this` would be unbound. Use `.call` or `.bind`, or call it as a method.
- **Using `arguments`.** Its elements are typed `any`, it is not a real array, and the compiler checks calls against the declared parameters, not against what `arguments` reads (`TS2554`). Use a rest parameter, `...args: T[]`.
- **Expecting an arrow function to take a `this` parameter.** An arrow has no `this` of its own. It uses the `this` of the surrounding code, so tsc rejects a `this` parameter on an arrow with `TS2730`. Declare `this` only on a regular `function`.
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
  - 'Call it with `.call`: `tick.call(t)`. The first `.call` argument becomes `this`.'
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
