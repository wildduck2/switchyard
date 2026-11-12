---
id: this-parameters
title: this parameters
summary: "A method's `this` is decided by how the method is called, not where it was written — so the moment you pull a method off its object and call it on its own, `this` is lost and the code crashes. TypeScript catches this at compile time when the method's `this` type is known, reporting `TS2684`. This lesson declares `this` in a method type, uses the polymorphic `this` return type to build a fluent chain, watches the compiler catch a detached method before it can crash, and fixes it with `.bind`."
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
    note: "The runtime rules for what `this` is in every calling style. The behaviour this lesson types; the module [[this-prototypes-and-mixins]] goes deeper into the mechanics."
  - title: "TypeScript: strictBindCallApply"
    url: https://www.typescriptlang.org/tsconfig/#strictBindCallApply
    kind: docs
    note: "The strict flag that type-checks `.bind`, `.call` and `.apply` against the function's parameters, so the fix at the end of this lesson is itself checked."
---

## this depends on the call, and that is a trap

In a regular method, `this` is not fixed when you write the code — it is set when the method is *called*. Call `obj.method()` and `this` is `obj`. But pull `method` off `obj` into a plain variable and call that, and the connection to `obj` is gone — `this` is `undefined`, and the first `this.something` throws. This is one of JavaScript's most common bugs, and the [[narrowing]] you have learned cannot see it, because it is about *how a value is called*, not what type it is.

TypeScript's help is a **`this` parameter**: a fake first parameter named `this`, carrying the type `this` must have. It is not a real argument — the caller never passes it and it is erased at runtime — but it lets the compiler check that every call supplies the right `this`. (You met the basics of the `this` parameter with `.call` in [[functions]]; this lesson is about catching the method that *loses* its `this`.)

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

`add(this: Box, item: string)` declares that calling `add` requires `this` to be a `Box`. The line `const add = box.add` detaches the method, and `add("duck")` calls it with no object in front — so `this` would be unbound. `TS2684` names exactly that: the `this` you would actually get is `void` ("no bound `this`"), and `void` is not a `Box`. The compiler caught a crash that would otherwise happen only at runtime, when `this.items` threw.

```quiz
id: tp-lost-this
question: "A method `add(this: Box, ...)` is copied with `const add = box.add` and then called as `add(\"x\")`. Why is this a `TS2684` error?"
options:
  - text: "Calling `add` bare leaves `this` unbound (`void`), which is not the `Box` the method's `this` parameter requires"
    correct: true
  - "`add` is now a different function"
  - "`this` parameters make a method uncopyable"
  - "The argument `\"x\"` is the wrong type"
explain: "Detaching a method from its object loses the `this` binding. The declared `this: Box` lets the compiler see that the detached call would run with no `this`, so it reports TS2684 instead of letting the program crash."
```

## Returning this to chain calls

Beyond catching lost `this`, the `this` type is also something you can *return*. When a method returns `this`, each call hands back the same object, so calls chain — a **fluent** interface. The special type `this` means "whatever object this method was called on," which is more precise than naming the interface, because it follows subtypes down:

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

Each method does its work and ends with `return this`, and its return type is the polymorphic `this` type. So `calc.add(3)` returns `calc`, `.scale(4)` returns it again, `.add(1)` once more — and `.value` reads the final number. The arithmetic is `(0 + 3) * 4 + 1 = 13`. Because the return type is `this` and not `Chainable`, a type that *extends* `Chainable` would chain and keep its own richer type, instead of being flattened back to the base — the reason builders and query helpers type their methods this way.

## Restoring a lost this

When you do need to pass a method around as a standalone function — to `setTimeout`, an event handler, an array callback — you reattach its `this` with `.bind`. `box.add.bind(box)` produces a new function permanently bound to `box`, which satisfies the `this: Box` requirement:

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

`.bind(box)` is the fix for the `TS2684` from the first example: the returned function carries `box` as its `this` for good, so the later `add("duck")` and `add("swan")` both push into `box.items`, and the log shows both. Under the `strictBindCallApply` flag (on with `strict`), `.bind` is itself type-checked — passing the wrong object to `.bind` is an error too. An arrow function is the other common fix: an arrow has no `this` of its own, so a method written as an arrow closes over the surrounding `this` and cannot be detached from it.

```mistakes
- **Detaching a method and calling it bare.** `const f = obj.method; f()` loses `this`. With a `this` parameter it is a TS2684 error; without one, under `strict`, it is an implicit-`this` error. Use `.bind`, an arrow, or call it as `obj.method()`.
- **Returning the interface name instead of `this`.** `add(n: number): Chainable` chains, but flattens a subtype back to `Chainable`. Return `this` to preserve the caller's exact type down a subtype chain.
- **Putting a `this` parameter on an arrow function.** Arrows have no own `this`, so `this` is meaningless on them. Declare `this` only on a regular method or `function`.
- **Thinking `.bind` mutates the original.** `.bind` returns a *new* function; the original method is unchanged. Keep and call the bound result, not the method you bound from.
```

## Practice

```task
id: tp-fluent-builder
title: Chain methods with a this return
goal: |
  Work in `~/lab/functions-as-types/thisparam`. Write `query.ts` with an interface `Query` that has a `parts: string[]` and two methods, `select(col: string): this` and `from(table: string): this`, each of which pushes a word onto `parts` and returns `this`. Build a `Query` whose `parts` starts empty, chain `select("name").from("users")`, and print the joined parts:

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
  Still in `~/lab/functions-as-types/thisparam`, write `detach.ts` with an interface `Meter` holding a `reading: number` and a method `bump(this: Meter): void` that increments `reading`. Make a `Meter`, copy the method into a plain `const tick = meter.bump`, then call `tick()`. Confirm the compiler rejects the detached call.

  Run `tsc --noEmit detach.ts` and confirm the error is `TS2684` — the detached call has no `this`.
setup: |
  mkdir -p /home/learner/lab/functions-as-types/thisparam
hints:
  - 'Declare the `this` parameter: `bump(this: Meter): void`.'
  - 'Detach with `const tick = meter.bump` — no object in front.'
  - 'Calling `tick()` is the TS2684 error.'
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
