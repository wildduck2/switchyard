---
id: methods-and-call-signatures
title: Methods and call signatures
summary: "A shape can hold behaviour, not just data. A method member types a function the object carries and can use `this` to reach its own data; a call signature makes the whole object itself callable, like a function; a construct signature makes it callable with `new`. This lesson writes all three, and points to where functions as types and classes pick each up in depth."
minutes: 22
objectives:
  - "Type a method member on an object type"
  - "Reach the object's own data from a method with `this`"
  - "Describe a callable value with a call signature"
  - "Describe a newable value with a construct signature"
  - "Choose a method, a call signature or a construct signature for a shape"
sources:
  - title: "TypeScript Handbook: Call Signatures"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#call-signatures
  - title: "TypeScript Handbook: Construct Signatures"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#construct-signatures
  - title: "MDN: Method definitions"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Functions/Method_definitions
resources:
  - title: "TypeScript Handbook: Function Type Expressions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#function-type-expressions
    kind: docs
    note: "The plain `(x: number) => number` form for a function-valued member, and how it compares with the call-signature form used here. The functions-as-types module goes deep on both."
  - title: "MDN: this"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/this
    kind: reference
    note: "What `this` refers to inside a method, and the runtime rules that decide it. A method's `this` is the object it was called on — worth a careful read, as `this` trips up newcomers."
---

## Methods: behaviour a shape carries

An object member can be a function. Written with the method shorthand — a name, a parameter list, and a return type — it types a function the object holds, and inside it `this` refers to the object itself:

```console runnable
$ mkdir -p ~/lab/objects-and-interfaces/methods

$ cd ~/lab/objects-and-interfaces/methods

$ cat > method.ts <<'EOF'
interface Counter {
  value: number
  inc(by: number): number
}
const c: Counter = {
  value: 5,
  inc(by) {
    return this.value + by
  },
}
console.log(c.value)
console.log(c.inc(3))
EOF

$ node method.ts
5
8
```

`inc(by: number): number` is the method signature — it says `Counter` has an `inc` that takes a `number` and returns a `number`. In the implementation, `inc(by)` needs no annotation on `by` because the type is already known from `Counter`. Inside, `this.value` reaches the object's own `value`, so `c.inc(3)` is `5 + 3`, which is `8`. A method is just a function-valued member; the shorthand is the readable way to type one.

## Call signatures: a shape that is itself callable

Sometimes the object *is* a function — you call it directly. A **call signature** describes that: a member with no name, just a parameter list and return type, inside the braces. Any value of the type can be invoked:

```console runnable
$ cat > callsig.ts <<'EOF'
interface Greeter {
  (name: string): string
}
const greet: Greeter = (name) => `Hi, ${name}!`
console.log(greet("Ada"))
EOF

$ node callsig.ts
Hi, Ada!
```

`(name: string): string` with no member name is the call signature — it says a `Greeter` is a thing you call with a `string` to get a `string` back. So `greet` is a function, and `greet("Ada")` runs it. Why not just write `(name: string) => string`? Because a call signature lives in an object type, you can give a callable *extra named members too* — a function that also has properties, like `greet.lang = "en"`. That is exactly how you type a function object, the pattern the [[functions-as-types]] module builds on.

## Construct signatures: a shape you call with new

A **construct signature** is a call signature with `new` in front. It describes something you invoke with `new` to get an object back — a class, or a factory that behaves like one:

```console runnable
$ cat > ctor.ts <<'EOF'
interface Point { x: number; y: number }
interface PointCtor {
  new (x: number, y: number): Point
}
class P {
  x: number
  y: number
  constructor(x: number, y: number) {
    this.x = x
    this.y = y
  }
}
const Make: PointCtor = P
const p = new Make(3, 4)
console.log(p.x, p.y)
EOF

$ node ctor.ts
3 4
```

`new (x: number, y: number): Point` says: call this with `new` and two numbers, get a `Point`. A class is a value whose type has a construct signature, so the class `P` is assignable to `PointCtor`, and `new Make(3, 4)` builds a `Point`. This is how you type "pass me a class to instantiate" — a constructor as a parameter. Classes get a module of their own ([[classes]]); here the point is that a construct signature is how a *shape* describes a newable thing.

```quiz
id: mcs-call-vs-construct
question: "What does the `new` in `{ new (x: number): Point }` add compared with `{ (x: number): Point }`?"
options:
  - text: "It describes a value you call with `new` to construct an object, rather than a plain callable"
    correct: true
  - "It makes the signature run faster"
  - "It marks the member as readonly"
  - "Nothing — `new` is ignored in a type"
explain: "A call signature `(x) => T` describes something you just call. Adding `new` makes it a construct signature: something you call with `new`, which is how you type a class or a constructor you receive as an argument."
```

```mistakes
- **Annotating a method's parameters twice.** In the implementation, `inc(by)` already knows `by` is a `number` from the interface. Re-annotating is noise, and a mismatched annotation is an error.
- **Confusing a method with a call signature.** `inc(by: number): number` is a *named member* that is a function. `(name: string): string` with no name makes the *whole object* callable. Different things.
- **Reaching for a construct signature when a call signature is meant.** Only use `new (...)` for something invoked with `new`. A plain factory function that returns an object uses a call signature, not a construct signature.
- **Expecting `this` to always be the object.** Inside a method `this` is the object it was *called on*; detached or re-bound, `this` can be something else. The this-parameter lessons in the functions modules cover the sharp edges.
```

## Practice

```task
id: mcs-callable
title: Type a callable formatter
goal: |
  Work in `~/lab/objects-and-interfaces/methods`. Write `fmt.ts` with an interface `Formatter` that is a call signature taking a `string` label and a `number`, returning a `string`. Implement it so `money("total", 42)` returns `"total: $42"`, and print that:

  ```
  total: $42
  ```
setup: |
  mkdir -p /home/learner/lab/objects-and-interfaces/methods
hints:
  - 'A call signature has no member name: `(label: string, n: number): string`.'
  - 'Implement it with an arrow: `(label, n) => ...`.'
  - 'Build the string with a template literal.'
checks:
  - name: The callable formats the pair
    run: cd /home/learner/lab/objects-and-interfaces/methods && node fmt.ts
    expect: 'total: $42'
solution: |
  cd ~/lab/objects-and-interfaces/methods
  cat > fmt.ts <<'EOF'
  interface Formatter {
    (label: string, n: number): string
  }
  const money: Formatter = (label, n) => `${label}: $${n}`
  console.log(money("total", 42))
  EOF
  node fmt.ts
```

```task
id: mcs-method
title: Give a shape a method
goal: |
  Still in `~/lab/objects-and-interfaces/methods`, write `stack.ts` with an interface `NumStack` holding `items: number[]`, a method `push(n: number): number` that pushes and returns the new length, and a method `pop(): number | undefined` that pops. Build one, push `10` then `20`, pop once, and print each result:

  ```
  1
  2
  20
  ```
setup: |
  mkdir -p /home/learner/lab/objects-and-interfaces/methods
hints:
  - 'Methods use `this.items` to reach the array.'
  - '`push` returns `this.items.push(n)`, which is already the new length.'
  - '`pop` returns `this.items.pop()`, whose type is `number | undefined`.'
checks:
  - name: The stack pushes and pops
    run: cd /home/learner/lab/objects-and-interfaces/methods && node stack.ts
    expect: |
      1
      2
      20
solution: |
  cd ~/lab/objects-and-interfaces/methods
  cat > stack.ts <<'EOF'
  interface NumStack {
    items: number[]
    push(n: number): number
    pop(): number | undefined
  }
  const s: NumStack = {
    items: [],
    push(n) {
      this.items.push(n)
      return this.items.length
    },
    pop() {
      return this.items.pop()
    },
  }
  console.log(s.push(10))
  console.log(s.push(20))
  console.log(s.pop())
  EOF
  node stack.ts
```
