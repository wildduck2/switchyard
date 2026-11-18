---
id: call-apply-and-bind
title: call, apply and bind
summary: "Every function has three methods for setting `this` and its arguments by hand. `call` runs the function with a `this` you choose and the arguments listed one by one. `apply` does the same but takes the arguments as an array. `bind` returns a new function with `this` fixed, to call later. This lesson runs all three on a function with a typed `this` parameter, so the compiler checks that the `this` you pass fits. It also compares `apply` with the spread syntax that has mostly replaced it, and shows where it still reads well."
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
    note: "The `this` parameter from the previous lesson is what lets the compiler check `call`, `apply` and `bind` here. It matches the `this` you pass against it."
  - title: "MDN: Spread syntax"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Spread_syntax
    kind: reference
    note: "The `...arr` syntax that spreads an array into separate arguments. It replaces most uses of `.apply`."
---

## Three ways to set this

A `this` parameter declares what `this` should be, and `call`, `apply` and `bind` are how you set it. Every function has all three. `call` takes the `this` value first, then the arguments one by one. `apply` takes the `this` value first, then the arguments as a single array. `bind` takes the `this` value and returns a new function with that `this` fixed, which you call later:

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

All three set `this` to `user`, so `this.name` is `"Ada"` every time. They differ only in how you pass the arguments. `greet.call(user, "Hello")` passes the greeting directly. `greet.apply(user, ["Hi"])` passes it inside an array, which is handy when you already have one. `greet.bind(user)` sets `this` and returns a new function, `hey`, that remembers it, so `hey("Hey")` supplies only the greeting. Because `greet` declared `this: { name: string }`, the compiler checks that `user` fits that shape on each of these calls. Pass an object without a `name` and it is an error.

```quiz
id: cab-three-methods
question: "What is the difference between `fn.call` and `fn.bind`?"
options:
  - text: "`call` runs the function now, while `bind` returns a new function with `this` fixed, to run later"
    correct: true
  - "They are identical: `bind` is the older name for `call`"
  - "`call` takes an array of arguments, while `bind` takes them one by one"
  - "`bind` runs the function now, while `call` returns a new function to run later"
explain: "`call` and `apply` run the function immediately. `bind` does not run it. It returns a new function with `this` fixed, and optionally some leading arguments too, which you can store and call later. `apply` is the same as `call` except that it takes the arguments as an array."
```

## apply versus spread

`apply` once had a use nothing else covered: passing an array of values to a function that expects separate arguments. The usual example is `Math.max`, which takes any number of numbers but not an array. Modern code does this with the spread syntax `...` instead, and the two give the same result:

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

`Math.max.apply(null, nums)` spreads the array through `apply`, with `null` for `this` because `Math.max` does not use it. `Math.max(...nums)` spreads it with `...`. Both find `9`. The spread form is clearer and needs no placeholder `this`, so it is the one to write. `apply` still reads well in a wrapper that forwards both its `this` and its arguments to another function, as in `fn.apply(this, args)`, although `fn.call(this, ...args)` does the same. For spreading a known array, use `...`. The [[this-prototypes-and-mixins]] module covers `this` across methods, prototypes and mixins in depth.

```mistakes
- **Confusing `call` and `apply`.** `call` takes arguments one by one, and `apply` takes them in an array. `fn.call(obj, 1, 2)` does the same as `fn.apply(obj, [1, 2])`.
- **Expecting `bind` to call the function.** `bind` only returns a new function. You still have to call the result, as in `const g = f.bind(obj)` followed by `g()`.
- **Using `apply` to spread an array.** Write `Math.max(...nums)`, not `Math.max.apply(null, nums)`. Spread is clearer and needs no placeholder `this`.
- **Passing a `this` that does not fit.** With a typed `this` parameter, `fn.call(wrongObj, ...)` is a compile error when `wrongObj` lacks the required shape. That check is why you declare `this` at all.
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
  - 'Call the bound function: `hi("Hello")`. It supplies only the greeting.'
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
