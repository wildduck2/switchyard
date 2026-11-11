---
id: how-this-is-bound
title: "How this is bound"
summary: "The value of `this` inside a function is not fixed when the function is written — it is decided every time the function is called, by *how* it is called. Four rules settle it: a method call binds `this` to the object before the dot, a plain call leaves it `undefined` in strict mode, `call`/`apply`/`bind` set it explicitly, and `new` points it at a fresh instance. This lesson walks each rule with real output, shows the classic bug where a method pulled off its object loses its `this`, and uses TypeScript's `this` parameter to catch a wrong call before it runs."
minutes: 26
objectives:
  - "Determine `this` from the call site, not the definition site"
  - "Apply the four binding rules: method, default, explicit, and `new`"
  - "Explain why a detached method call loses its `this` and throws"
  - "Set `this` explicitly with `call`, `apply` and `bind`"
  - "Annotate a `this` parameter to make TypeScript reject a wrong call"
sources:
  - title: "MDN: this"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/this
  - title: "TypeScript Handbook: this parameters"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#declaring-this-in-a-function
  - title: "MDN: Function.prototype.call"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Function/call
resources:
  - title: "MDN: Function.prototype.bind"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Function/bind
    kind: reference
    note: "The method that returns a new function with `this` permanently fixed — the standard fix when you must pass a method somewhere that would otherwise strip its `this`."
  - title: "TypeScript Handbook: Functions — this"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#this-at-runtime-in-classes
    kind: docs
    note: "How `this` behaves at runtime in class methods, and why an unbound method reference is a type-checked hazard TypeScript can warn about."
---

## The call site decides

In most languages a method always knows what object it belongs to. JavaScript does not work that way. The `this` inside a function is a hidden parameter, filled in fresh **on every call**, and what fills it depends entirely on how the call is written — not on where the function was defined. There are four rules, and the first two are easiest to see side by side. Start with a method called the ordinary way, then the *same* method pulled off its object and called alone:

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

`c.inc()` is a **method call**: the thing before the dot is `c`, so `this` is `c`, and `this.count` climbs 1, then 2. Then `const fn = c.inc` copies the function out — just the function, with no attached object. Calling `fn()` is a **plain call**: there is nothing before a dot, so the method rule does not apply. Inside a class (class bodies are always strict mode) a plain call leaves `this` as `undefined`, and `undefined.count` throws. The function never changed; only the call did. This is the single most common `this` bug in JavaScript, and the next lesson's arrow functions exist largely to avoid it.

```quiz
id: htib-call-site
question: "A method `obj.run` is copied with `const r = obj.run`, then called as `r()`. What is `this` inside that call?"
options:
  - text: "`undefined` — a plain call in strict mode binds no object, so `this.anything` throws"
    correct: true
  - "`obj` — `this` is fixed to where the method was defined"
  - "The `r` variable"
  - "The global object, always"
explain: "`this` is set by the call site. `r()` has nothing before a dot, so the method rule does not apply; in strict mode (which includes every class body and ES module) a plain call binds `this` to `undefined`. Copying the function detached it from `obj`."
```

## Setting this on purpose: call, apply, bind

When you want to choose `this` yourself, three function methods do it. `call` and `apply` invoke the function immediately with a `this` you supply — `call` takes the arguments one by one, `apply` takes them as an array. `bind` is different: it does not call anything, it returns a *new* function with `this` locked in for every future call:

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

Each line picks `this` explicitly: `call(ada, …)` runs `greet` with `this` as `ada`, `apply(grace, […])` does the same with `grace` and an argument array, and `bind(ada)` hands back `greetAda`, a function that will use `ada` as `this` no matter how it is later called. `bind` is the real-world tool: when you must pass a method into something that would otherwise strip its `this` — an event handler, a `setTimeout`, a callback — `obj.method.bind(obj)` keeps it attached. (The first parameter here, `this: { name: string }`, is explained just below.) The fourth and last rule is `new`: calling a constructor with `new` creates a brand-new object and binds `this` to it, which is the class story from [[classes]].

## TypeScript's this parameter

TypeScript can type-check `this` itself. You declare a fake first parameter named `this` — it is erased at compile time and is not a real argument — giving the type that `this` must be. Then a call with the wrong (or missing) `this` is a compile error, not a runtime surprise:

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

`TS2684` catches the detached call. `greet` says "my `this` must be `{ name: string }`," but `detached("hi")` is a plain call whose `this` would be `void` (nothing), which is not that type — so the compiler refuses it. The `this` parameter costs nothing at runtime (it vanishes in the emitted JavaScript) and turns the most common `this` mistake into a red squiggle. Note the column: the error points at `detached` on line 6, the call site, because the call site is where `this` is decided.

```quiz
id: htib-bind
question: "What does `greet.bind(ada)` return?"
options:
  - text: "A new function that always runs `greet` with `this` fixed to `ada`"
    correct: true
  - "The string result of calling `greet` once with `ada`"
  - "`ada`, with `greet` attached as a method"
  - "Nothing; `bind` mutates `greet` in place"
explain: "`bind` does not call the function. It returns a new function whose `this` is permanently `ada`, for every later call. `call` and `apply` invoke immediately; `bind` defers."
```

```mistakes
- **Thinking `this` is fixed where a function is written.** It is chosen at the call site, every call. The same function has different `this` depending on how it is invoked.
- **Passing a method as a callback and losing `this`.** `setTimeout(obj.tick, 100)` strips the object; inside, `this` is `undefined` and it throws. Pass `obj.tick.bind(obj)` or an arrow (next lesson).
- **Confusing `call`/`apply` with `bind`.** `call` and `apply` run the function now; `bind` returns a new function to run later. Expecting `bind` to call immediately gives you a function object, not a result.
- **Reading `apply`'s arguments as separate values.** `apply` takes the arguments as one array: `fn.apply(obj, [a, b])`, not `fn.apply(obj, a, b)`.
```

## Practice

```task
id: htib-borrow
title: Borrow a method with call
goal: |
  Work in `~/lab/this-prototypes-and-mixins`. Write `borrow.ts` with an object `counter = { total: 0, add(n: number) { this.total += n; return this.total } }`, and a *second* object `other = { total: 100 }`. Call `counter.add` normally once with `5`, then use `counter.add.call(other, 5)` to run the same method with `this` set to `other`. Print the result of each call, one per line.

  The output must be exactly:

  ```
  5
  105
  ```
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - 'A method call `counter.add(5)` binds `this` to `counter`.'
  - '`counter.add.call(other, 5)` runs the same function with `this` set to `other`.'
  - '`other` starts at 100, so the borrowed call returns 105.'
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
  Still in `~/lab/this-prototypes-and-mixins`, write `guard.ts` with a function `label(this: { tag: string })` that returns `"[" + this.tag + "]"`. Then copy it into a plain variable and call it with no object, so the compiler rejects the call.

  Confirm the compiler catches it: `tsc --noEmit guard.ts` must report a `TS2684` error.
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - 'The `this` parameter is a fake first parameter: `function label(this: { tag: string }) { ... }`.'
  - 'Assign `const loose = label`, then call `loose()` — a plain call with no `this`.'
  - 'Grep the compiler output for `TS2684`.'
checks:
  - name: The wrong-this call is a TS2684 error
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
