---
id: call-apply-and-bind
title: call, apply and bind
summary: "Every function carries three methods for controlling `this` and its arguments by hand. `call` invokes the function with a `this` you name and the arguments listed one by one; `apply` is the same but takes the arguments as an array; and `bind` returns a *new* function with `this` locked in, to call later. This lesson runs all three against a function with a typed `this` parameter — so the compiler checks that the `this` you supply actually fits — and shows the one place `apply` still earns its keep against the spread operator that has mostly replaced it."
minutes: 20
objectives:
  - "Invoke a function with an explicit `this` and listed arguments using `.call`"
  - "Do the same with the argument array form, `.apply`"
  - "Lock in `this` ahead of time with `.bind`, producing a new function"
  - "See the compiler check the `this` argument against a typed `this` parameter"
  - "Prefer spread over `.apply`, and know the case where `.apply` still fits"
sources:
  - title: "MDN: Function.prototype.call()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Function/call
  - title: "MDN: Function.prototype.apply()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Function/apply
  - title: "MDN: Function.prototype.bind()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Function/bind
resources:
  - title: "TypeScript Handbook: Declaring this in a Function"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#declaring-this-in-a-function
    kind: docs
    note: "The `this` parameter from the previous lesson is what makes `call`, `apply` and `bind` type-checked here — the compiler matches the `this` you pass against it."
  - title: "MDN: Spread syntax"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Spread_syntax
    kind: reference
    note: "The `...arr` that spreads an array into separate arguments, and the modern replacement for most uses of `.apply`."
---

## Three ways to set this

A `this` parameter declares what `this` should be; `call`, `apply` and `bind` are how you actually set it. Every function has all three. `call` takes the `this` value first, then the arguments listed individually. `apply` takes the `this` value first, then the arguments as a single array. `bind` takes the `this` value and returns a brand-new function with that `this` baked in, which you call later:

```console runnable
$ mkdir -p ~/lab/functions/cab

$ cd ~/lab/functions/cab

$ cat > cab.ts <<'EOF'
function greet(this: { name: string }, greeting: string): string {
  return `${greeting}, ${this.name}`
}
const user = { name: "Ada" }
console.log(greet.call(user, "Hello"))
console.log(greet.apply(user, ["Hi"]))
const hey = greet.bind(user)
console.log(hey("Hey"))
EOF

$ node cab.ts
Hello, Ada
Hi, Ada
Hey, Ada
```

All three set `this` to `user`, so `this.name` is `"Ada"` every time. The difference is purely in how you hand over the pieces. `greet.call(user, "Hello")` passes the greeting directly. `greet.apply(user, ["Hi"])` passes it inside an array — handy when you already *have* an array. `greet.bind(user)` sets `this` and hands back a new function `hey` that remembers it, so `hey("Hey")` supplies only the greeting. Because `greet` declared `this: { name: string }`, the compiler checked that `user` fits that shape on every one of these calls — pass an object without a `name` and it would be an error.

```quiz
id: cab-three-methods
question: "What is the difference between `fn.call` and `fn.bind`?"
options:
  - text: "`call` invokes the function now with the given `this`; `bind` returns a new function with `this` locked in, to invoke later"
    correct: true
  - "They are identical"
  - "`call` takes an array of arguments; `bind` takes them individually"
  - "`bind` invokes immediately; `call` returns a new function"
explain: "`call` (and `apply`) invoke the function immediately. `bind` does not invoke it — it produces a new function with `this` (and optionally some leading arguments) fixed, which you store and call whenever you want. `apply` is the array-argument sibling of `call`."
```

## apply versus spread

`apply`'s array form once had a unique use: spreading an array of values into a function that expects separate arguments. The classic example is `Math.max`, which takes any number of numbers but not an array. Modern code does this with the **spread** operator `...` instead, and the two give the same result:

```console runnable
$ cat > maxapply.ts <<'EOF'
const nums = [3, 7, 2, 9, 4]
console.log(Math.max.apply(null, nums))
console.log(Math.max(...nums))
EOF

$ node maxapply.ts
9
9
```

`Math.max.apply(null, nums)` spreads the array through `apply` — `null` for `this`, since `Math.max` does not use it — and `Math.max(...nums)` spreads it with `...`. Both find `9`. The spread form is clearer and does not require a throwaway `this`, so it is the one to write. `apply` still wins in the rare case where you must forward *both* an unknown `this` and an unknown argument array together — passing a call straight through to another function — but for spreading a known array, use `...`. The deeper story of `this` across methods, prototypes and mixins is the subject of [[this-prototypes-and-mixins]].

```mistakes
- **Confusing `call` and `apply`.** `call` takes arguments one by one; `apply` takes them in an array. `fn.call(obj, 1, 2)` equals `fn.apply(obj, [1, 2])`.
- **Expecting `bind` to call the function.** `bind` only returns a new function. You still have to call the result. `const g = f.bind(obj)` then `g()`.
- **Reaching for `apply` to spread an array.** Use `Math.max(...nums)`, not `Math.max.apply(null, nums)`. Spread is clearer and needs no dummy `this`.
- **Passing a `this` that does not fit.** With a typed `this` parameter, `fn.call(wrongObj, ...)` is a compile error when `wrongObj` lacks the required shape. That check is the whole point of declaring `this`.
```

## Practice

```task
id: cab-bind
title: Lock in this with bind
goal: |
  Work in `~/lab/functions/cab`. Write `hire.ts` with a function `greet(this: { name: string }, greeting: string)` that returns `` `${greeting}, ${this.name}!` ``. Make an object `{ name: "Grace" }`, use `.bind` to lock `this` to it, and call the bound function with `"Hello"`:

  ```
  Hello, Grace!
  ```
setup: |
  mkdir -p /home/learner/lab/functions/cab
hints:
  - 'Declare the `this` parameter: `function greet(this: { name: string }, greeting: string)`.'
  - 'Bind it: `const hi = greet.bind({ name: "Grace" })`.'
  - 'Call the bound function: `hi("Hello")` — it supplies only the greeting.'
checks:
  - name: The bound function greets Grace
    run: cd /home/learner/lab/functions/cab && node hire.ts
    expect: 'Hello, Grace!'
  - name: It uses bind
    run: cd /home/learner/lab/functions/cab && grep -Eq '.bind.' hire.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/functions/cab
  cat > hire.ts <<'EOF'
  function greet(this: { name: string }, greeting: string): string {
    return `${greeting}, ${this.name}!`
  }
  const hi = greet.bind({ name: "Grace" })
  console.log(hi("Hello"))
  EOF
  node hire.ts
```
