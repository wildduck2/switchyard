---
id: this-parameters
title: this parameters
summary: "A method's `this` is set by how the method is called, not where it was written. Copy a method off its object and call it on its own, and `this` is no longer that object, so the code crashes. TypeScript catches this at compile time when the method declares its `this` type, and reports `TS2684`. This lesson declares `this` in a method type, uses the polymorphic `this` return type to build a fluent chain, watches the compiler catch a detached method before it can crash and fixes it with `.bind`."
minutes: 24
objectives:
  - "Declare the type of `this` inside a method with a `this` parameter"
  - "Return `this` to chain method calls fluently"
  - "Explain that `this` is bound by the call site, not the definition"
  - "Read the `TS2684` error when a method loses its `this`"
  - "Restore a detached method's `this` with `.bind`"
sources:
  - title: "TypeScript Handbook: this parameters"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#this-parameters
  - title: "TypeScript Handbook: this Types"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#this-types
  - title: "MDN: Function.prototype.bind()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Function/bind
resources:
  - title: "MDN: this"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/this
    kind: reference
    note: "The runtime rules for what `this` is in each calling style, which this lesson adds types to. [[this-prototypes-and-mixins]] goes deeper into the mechanics."
  - title: "TypeScript: strictBindCallApply"
    url: https://www.typescriptlang.org/tsconfig/#strictBindCallApply
    kind: docs
    note: "The flag, included in `strict`, that type-checks `.bind`, `.call` and `.apply` against the function's parameters. It is why the `.bind` fix later in this lesson is checked too."
---

## this depends on the call

In a regular method, `this` is not fixed when you write the code. It is set when the method is called. Call `obj.method()` and `this` is `obj`. Copy `method` off `obj` into a plain variable and call that, and the link to `obj` is gone, so the first `this.something` reads from the wrong place and throws. This is one of the most common bugs in JavaScript, and the narrowing you learned in [[narrowing]] cannot see it, because the problem is how a value is called and not what type it is.

TypeScript's answer is a `this` parameter, a fake first parameter named `this` that declares the type `this` must have. The caller never passes it and it is erased at runtime, but the compiler uses it to check that every call supplies the right `this`. You met the `this` parameter with `.call` in [[functions]]. This lesson is about catching the method that loses its `this`.

```console runnable
$ mkdir -p ~/lab/functions-as-types/thisparam

$ cd ~/lab/functions-as-types/thisparam

$ cat > lost.ts <<'EOF'
interface Box {
  items: string[]
  add(this: Box, item: string): void
}
const box: Box = {
  items: [],
  add(item) { this.items.push(item) },
}
const add = box.add
add("duck")
EOF

$ tsc --noEmit lost.ts
lost.ts(10,1): error TS2684: The 'this' context of type 'void' is not assignable to method's 'this' of type 'Box'.
```

`add(this: Box, item: string)` declares that calling `add` requires `this` to be a `Box`. The line `const add = box.add` detaches the method, and `add("duck")` calls it with no object in front, so there is no `this` to bind. `TS2684` reports that. The `this` the call would get is `void`, meaning no bound `this`, and `void` is not a `Box`. Run the file anyway and the crash is real:

```console runnable
$ node lost.ts
```
```text
TypeError: Cannot read properties of undefined (reading 'push')
```

`lost.ts` has no `import` or `export`, so Node runs it as a CommonJS script, the older module format, which does not run in strict mode. There, a bare call gets the global object as its `this`. `this.items` is `undefined` on the global object, and calling `.push` on it throws. In an ES module or a class, which run in strict mode, `this` is `undefined` itself, and the error names `items` instead. Either way the program crashes, and `tsc` caught it first.

```quiz
id: tp-lost-this
question: "A method `add(this: Box, ...)` is copied with `const add = box.add` and then called as `add(\"x\")`. Why is this a `TS2684` error?"
options:
  - text: "Because calling `add` bare leaves `this` unbound, typed `void`, and `void` is not the `Box` that the method's `this` parameter requires"
    correct: true
  - "Because `const add = box.add` makes a copy of the function, and the copy loses its type"
  - "Because a method with a `this` parameter cannot be assigned to a variable"
  - "Because the argument `\"x\"` does not match the `item: string` parameter"
explain: "Detaching a method from its object loses the `this` binding. With `this: Box` declared, the compiler can see that the detached call would run with no `this`, so it reports `TS2684` before the program can crash."
```

## Returning this to chain calls

The `this` type is also something you can return. When a method returns `this`, each call hands back the same object, so calls chain. This style is called a *fluent* interface. The special type `this` means the type of the object the method was called on. That is more precise than naming the interface, because it follows subtypes:

```console runnable
$ cat > fluent.ts <<'EOF'
interface Chainable {
  value: number
  add(n: number): this
  scale(n: number): this
}
const calc: Chainable = {
  value: 0,
  add(n) { this.value += n; return this },
  scale(n) { this.value *= n; return this },
}
console.log(calc.add(3).scale(4).add(1).value)
EOF

$ node fluent.ts
13
```

Each method does its work and ends with `return this`, and its return type is the polymorphic `this` type. So `calc.add(3)` returns `calc`, `.scale(4)` returns it again, `.add(1)` once more and `.value` reads the final number. The arithmetic is `(0 + 3) * 4 + 1 = 13`. Because the return type is `this` and not `Chainable`, an interface that extends `Chainable` with a `label()` method can still call `label()` after `add(1)`. If `add` returned `Chainable`, the chain would fall back to the base type after the first call, and `.add(1).label()` would be a `TS2339` error. That is why builders and query helpers type their methods this way.

## Restoring a lost this

When you need to pass a method around as a standalone function, such as to `setTimeout`, an event handler or an array callback, you reattach its `this` with `.bind`. `box.add.bind(box)` returns a new function that is bound to `box` for good, which satisfies the `this: Box` requirement:

```console runnable
$ cat > bound.ts <<'EOF'
interface Box {
  items: string[]
  add(this: Box, item: string): void
}
const box: Box = {
  items: [],
  add(item) { this.items.push(item) },
}
const add = box.add.bind(box)
add("duck")
add("swan")
console.log(box.items)
EOF

$ node bound.ts
[ 'duck', 'swan' ]
```

`.bind(box)` is the fix for the `TS2684` from the first example. The returned function always runs with `box` as its `this`, so the later `add("duck")` and `add("swan")` both push into `box.items`, and the log shows both. Under the `strictBindCallApply` flag, which `strict` turns on, `.bind` is type-checked too, and binding an object that is not a `Box` is a `TS2769` error. In a class, an arrow function is the other common fix. A class field written as an arrow, `add = (item: string) => { this.items.push(item) }`, takes the new instance as its `this` when the object is built, so it keeps working after you detach it. This does not carry over to an object literal. An arrow there takes the `this` from outside the literal, which is not the object.

```mistakes
- **Detaching a method and calling it bare.** `const f = obj.method; f()` loses `this`. With a `this` parameter, the call is a `TS2684` error. Without one, the compiler does not catch it, because `this` inside an object literal method or a class method is typed as the object. Use `.bind`, an arrow field in a class or a call written as `obj.method()`.
- **Returning the interface name instead of `this`.** `add(n: number): Chainable` chains, but a subtype falls back to `Chainable` after the first call. Return `this` to keep the caller's own type along the chain.
- **Putting a `this` parameter on an arrow function.** An arrow has no `this` of its own, so the compiler rejects the parameter with `TS2730`. Declare `this` only on a regular method or `function`.
- **Thinking `.bind` changes the original.** `.bind` returns a new function and leaves the original method unchanged. Keep the bound result and call that one.
```

## Practice

```task
id: tp-fluent-builder
title: Chain methods with a this return
goal: |
  Work in `~/lab/functions-as-types/thisparam`. Write `query.ts` with an interface `Query` that has a `parts: string[]` and two methods, `select(col: string): this` and `from(table: string): this`. Each method pushes a word onto `parts` and returns `this`. Build a `Query` whose `parts` starts empty, chain `select("name").from("users")` and print the joined parts:

  ```
  name users
  ```
setup: |
  mkdir -p /home/learner/lab/functions-as-types/thisparam
hints:
  - 'Each method returns the special type `this`: `select(col: string): this`.'
  - 'In the body, `this.parts.push(col); return this`.'
  - 'Print with `console.log(q.parts.join(" "))` after chaining.'
checks:
  - name: The chained methods build the query in order
    run: cd /home/learner/lab/functions-as-types/thisparam && node query.ts
    expect: 'name users'
  - name: The methods return the polymorphic this type
    run: cd /home/learner/lab/functions-as-types/thisparam && grep -Eq 'select\(col.*this' query.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/functions-as-types/thisparam
  cat > query.ts <<'EOF'
  interface Query {
    parts: string[]
    select(col: string): this
    from(table: string): this
  }
  const q: Query = {
    parts: [],
    select(col) { this.parts.push(col); return this },
    from(table) { this.parts.push(table); return this },
  }
  q.select("name").from("users")
  console.log(q.parts.join(" "))
  EOF
  node query.ts
```

```task
id: tp-catch-lost-this
title: Catch a detached method
goal: |
  Still in `~/lab/functions-as-types/thisparam`, write `detach.ts` with an interface `Meter` holding a `reading: number` and a method `bump(this: Meter): void` that increments `reading`. Make a `Meter`, copy the method into a plain `const tick = meter.bump` and then call `tick()`. Confirm the compiler rejects the detached call.

  Run `tsc --noEmit detach.ts` and confirm the error is `TS2684`, because the detached call has no `this`.
setup: |
  mkdir -p /home/learner/lab/functions-as-types/thisparam
hints:
  - 'Declare the `this` parameter: `bump(this: Meter): void`.'
  - 'Detach with `const tick = meter.bump`, no object in front.'
  - 'Calling `tick()` is the `TS2684` error.'
checks:
  - name: The detached call is rejected for a missing this
    run: cd /home/learner/lab/functions-as-types/thisparam && tsc --noEmit detach.ts 2>&1 | grep -q 'TS2684' && echo caught
    expect: caught
solution: |
  cd ~/lab/functions-as-types/thisparam
  cat > detach.ts <<'EOF'
  interface Meter {
    reading: number
    bump(this: Meter): void
  }
  const meter: Meter = {
    reading: 0,
    bump() { this.reading++ },
  }
  const tick = meter.bump
  tick()
  EOF
  tsc --noEmit detach.ts
```
