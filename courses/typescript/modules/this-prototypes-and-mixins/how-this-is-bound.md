---
id: how-this-is-bound
title: "How this is bound"
summary: "The value of `this` inside a function is not fixed when the function is written. It is decided on every call, by how the function is called. Four rules settle it. A method call binds `this` to the object before the dot, a plain call leaves it `undefined` in strict mode, `call`, `apply` and `bind` set it explicitly, and `new` points it at a new instance. This lesson walks through each rule with real output and shows the common bug where a method taken off its object loses its `this`. Then it uses a `this` parameter to make TypeScript catch a wrong call before it runs."
minutes: 26
objectives:
  - "Determine `this` from the call site, not the definition site"
  - "Apply the four binding rules for method calls, plain calls, explicit binding and `new`"
  - "Explain why a detached method call loses its `this` and throws"
  - "Set `this` explicitly with `call`, `apply` and `bind`"
  - "Annotate a `this` parameter to make TypeScript reject a wrong call"
sources:
  - title: "MDN: this"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/this
  - title: "TypeScript Handbook: More on Functions (Declaring this in a Function)"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#declaring-this-in-a-function
  - title: "MDN: Function.prototype.call"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Function/call
resources:
  - title: "MDN: Function.prototype.bind"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Function/bind
    kind: reference
    note: "The reference for `bind`, which returns a new function that calls the original with `this` set to the value you pass. It is the usual fix when you pass a method somewhere that would otherwise lose its `this`."
  - title: "TypeScript Handbook: Classes (this at Runtime in Classes)"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#this-at-runtime-in-classes
    kind: docs
    note: "The section shows a class method that prints `obj` instead of `MyClass` when it is called through another object, because `this` depends on how the function is called. The sections after it show two fixes, an arrow function property and a `this` parameter, which makes TypeScript reject the detached call with `TS2684`."
---

## The call site decides

In many languages, a method always knows the object it belongs to. JavaScript does not work that way. The `this` inside a function is a hidden parameter that is filled in again on every call, and what fills it depends only on how the call is written, not on where the function was defined. There are four rules, and the first two are easiest to see side by side. This file calls a method the ordinary way, then takes the same method off its object and calls it alone:

```console runnable
$ mkdir -p ~/lab/this-prototypes-and-mixins

$ cd ~/lab/this-prototypes-and-mixins

$ cat > detach.ts <<'EOF'
class Counter {
  count = 0
  inc() {
    this.count++
    return this.count
  }
}

const c = new Counter()
console.log(c.inc())
console.log(c.inc())

const fn = c.inc
try {
  console.log(fn())
} catch (e) {
  console.log((e as Error).name + ": " + (e as Error).message)
}
EOF

$ tsx detach.ts
1
2
TypeError: Cannot read properties of undefined (reading 'count')
```

`c.inc()` is a method call. The value before the dot is `c`, so `this` is `c`, and `this.count` goes to `1` and then `2`. Then `const fn = c.inc` copies the function out, with no object attached to it. Calling `fn()` is a plain call. Nothing comes before a dot, so the method rule does not apply. Class bodies always run in strict mode, where a plain call leaves `this` as `undefined`, so reading `this.count` throws. The `catch` prints the name and message of the error, `TypeError: Cannot read properties of undefined (reading 'count')`, which says that the code tried to read `count` from `undefined`. The function never changed, only the call did. This is the most common `this` bug in JavaScript, and the arrow-functions-and-this lesson, next in this module, shows how arrow functions avoid it.

```quiz
id: htib-call-site
question: "In strict mode code, a method `obj.run` is copied with `const r = obj.run` and then called as `r()`. What is `this` inside that call?"
options:
  - text: "`undefined`, because a plain call in strict mode binds no object, so reading a property of `this` throws"
    correct: true
  - "`obj`, because `this` is fixed where the method was defined"
  - "The function `r`, because a plain call binds `this` to the variable that holds the function"
  - "The global object, because a plain call always binds `this` to the global object"
explain: "`this` is set by the call site. `r()` has nothing before a dot, so the method rule does not apply. In strict mode, which covers every class body and every ES module, a plain call sets `this` to `undefined`. Copying the function separated it from `obj`."
```

## Setting `this` with `call`, `apply` and `bind`

When you want to choose `this` yourself, three methods that every function has do it. `call` and `apply` call the function at once with a `this` that you supply. `call` takes the arguments one by one, and `apply` takes them as an array. `bind` is different. It does not call anything, but returns a new function with `this` fixed for every later call:

```console runnable
$ cat > explicit.ts <<'EOF'
function greet(this: { name: string }, greeting: string) {
  return greeting + ", " + this.name
}

const ada = { name: "Ada" }
const grace = { name: "Grace" }

console.log(greet.call(ada, "hi"))        // this = ada
console.log(greet.apply(grace, ["hello"])) // this = grace, args as array

const greetAda = greet.bind(ada)           // returns a function with this fixed
console.log(greetAda("hey"))
EOF

$ tsx explicit.ts
hi, Ada
hello, Grace
hey, Ada
```

Each line picks `this` explicitly. `greet.call(ada, "hi")` runs `greet` with `this` as `ada` and prints `hi, Ada`. `greet.apply(grace, ["hello"])` does the same with `grace` and the arguments in an array, and prints `hello, Grace`. `greet.bind(ada)` returns `greetAda`, a function that uses `ada` as `this` however it is called later, so `greetAda("hey")` prints `hey, Ada`. Of the three, `bind` is the one that real code uses most. When you pass a method to something that would otherwise lose its `this`, such as an event handler, `setTimeout` or another callback, `obj.method.bind(obj)` keeps the object attached. The next section explains the first parameter of `greet`, `this: { name: string }`. The fourth rule is `new`. Calling a constructor with `new` creates a new object and binds `this` to it, which [[classes]] covers.

## The `this` parameter in TypeScript

TypeScript can type-check `this` itself. You declare a fake first parameter named `this`, with the type that `this` must have. It is erased at compile time and is not a real argument. Then a call with a wrong or missing `this` is a compile error, not a runtime surprise:

```console runnable
$ cat > thisparam.ts <<'EOF'
function greet(this: { name: string }, greeting: string) {
  return greeting + ", " + this.name
}

const detached = greet
detached("hi")
EOF

$ tsc --noEmit thisparam.ts
thisparam.ts(6,1): error TS2684: The 'this' context of type 'void' is not assignable to method's 'this' of type '{ name: string; }'.
```

`TS2684` catches the detached call. `greet` declares that its `this` must be `{ name: string }`, but `detached("hi")` is a plain call, so its `this` has the type `void`. That is not the declared type, so the compiler rejects the call. The position `(6,1)` points at `detached` on line 6, the call site, because the call site is where `this` is decided. The `this` parameter costs nothing at runtime, because it is removed from the emitted JavaScript, and it turns the most common `this` mistake into a compile error.

```quiz
id: htib-bind
question: "What does `greet.bind(ada)` return?"
options:
  - text: "A new function, because `bind` returns a function that always runs `greet` with `this` set to `ada`"
    correct: true
  - "A string, because `bind` calls `greet` once with `ada`"
  - "`ada`, because `bind` attaches `greet` to it as a method"
  - "Nothing, because `bind` changes `greet` in place"
explain: "`bind` does not call the function. It returns a new function whose `this` is `ada` on every later call. `call` and `apply` call the function at once, and `bind` lets you call it later."
```

```mistakes
- **Thinking `this` is fixed where a function is written.** It is chosen at the call site, on every call. The same function gets a different `this` depending on how it is called.
- **Passing a method as a callback and losing `this`.** `[1, 2].forEach(tally.add)` passes the function without its object. `forEach` calls it with `this` as `undefined`, so a class method that reads `this.total` throws. `setTimeout(obj.tick, 100)` loses the object too, and Node calls the function with its timer object as `this`. Pass `tally.add.bind(tally)`, or an arrow function as the arrow-functions-and-this lesson shows.
- **Confusing `call` and `apply` with `bind`.** `call` and `apply` run the function now, and `bind` returns a new function to run later. If you expect `bind` to call the function, you get a function object, not a result.
- **Passing the arguments of `apply` as separate values.** `apply` takes the arguments as one array, `fn.apply(obj, [a, b])`, not `fn.apply(obj, a, b)`.
```

## Practice

```task
id: htib-borrow
title: Borrow a method with call
goal: |
  Work in `~/lab/this-prototypes-and-mixins`. Write `borrow.ts` with three parts:

  - An object `counter = { total: 0, add(n: number) { this.total += n; return this.total } }`.
  - A second object `other = { total: 100 }`.
  - Two `console.log` calls. The first prints `counter.add(5)`, an ordinary method call. The second prints `counter.add.call(other, 5)`, which runs the same method with `this` set to `other`.

  The output of `tsx borrow.ts` must be exactly:

  ```
  5
  105
  ```
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - 'A method call `counter.add(5)` binds `this` to `counter`.'
  - '`counter.add.call(other, 5)` runs the same function with `this` set to `other`.'
  - '`other` starts at `100`, so the borrowed call returns `105`.'
checks:
  - name: Both calls print their running total
    run: cd /home/learner/lab/this-prototypes-and-mixins && tsx borrow.ts
    expect: |
      5
      105
solution: |
  cd ~/lab/this-prototypes-and-mixins
  cat > borrow.ts <<'EOF'
  const counter = {
    total: 0,
    add(n: number) {
      this.total += n
      return this.total
    },
  }
  const other = { total: 100 }

  console.log(counter.add(5))
  console.log(counter.add.call(other, 5))
  EOF
  tsx borrow.ts
```

```task
id: htib-this-param
title: Catch a wrong this with a this parameter
goal: |
  Work in `~/lab/this-prototypes-and-mixins`. Write `guard.ts` with two parts:

  - A function `label(this: { tag: string })` that returns `"[" + this.tag + "]"`.
  - A copy of `label` in a plain variable, called with no object, which the compiler rejects.

  The check runs `tsc --noEmit guard.ts`, and its output must contain `TS2684`.
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - 'The `this` parameter is a fake first parameter, as in `function label(this: { tag: string }) { ... }`.'
  - 'Assign `const loose = label`, then call `loose()`, a plain call with no `this`.'
  - 'The check searches the `tsc` output for `TS2684`.'
checks:
  - name: The call with no this object is a TS2684 error
    run: cd /home/learner/lab/this-prototypes-and-mixins && tsc --noEmit guard.ts 2>&1 | grep -q 'TS2684' && echo caught
    expect: caught
solution: |
  cd ~/lab/this-prototypes-and-mixins
  cat > guard.ts <<'EOF'
  function label(this: { tag: string }) {
    return "[" + this.tag + "]"
  }

  const loose = label
  loose()
  EOF
  tsc --noEmit guard.ts 2>&1 | grep 'TS2684'
```
