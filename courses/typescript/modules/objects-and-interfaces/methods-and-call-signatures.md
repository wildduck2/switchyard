---
id: methods-and-call-signatures
title: Methods and call signatures
summary: "A shape can hold behaviour as well as data. A method member types a function the object carries, and the method can use `this` to reach the object's data. A call signature makes the object itself callable, like a function, and a construct signature makes it callable with `new`. This lesson writes all three and points to the modules that cover functions as types and classes in depth."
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
    note: "The plain `(x: number) => number` form for a function-valued member, and how it compares with the call-signature form used here. [[functions-as-types]] covers both in depth."
  - title: "MDN: this"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/this
    kind: reference
    note: "What `this` refers to inside a method, and the runtime rules that decide it. A method's `this` is the object it was called on, and the rules for `this` often catch newcomers out."
---

## Methods: behaviour a shape carries

An object member can be a function. Written with the method shorthand, which is a name, a parameter list and a return type, it types a function the object holds, and inside it `this` refers to the object:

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

`inc(by: number): number` is the method signature. It says `Counter` has an `inc` that takes a `number` and returns a `number`. In the implementation, `inc(by)` needs no annotation on `by`, because the type already comes from `Counter`. Inside, `this.value` reaches the object's own `value`, so `c.inc(3)` is `5 + 3`, which is `8`. A method is a function-valued member, and the shorthand is the readable way to type one.

## Call signatures: a shape that is itself callable

Sometimes the object is itself a function that you call directly. A *call signature* describes that. It is a member with no name, only a parameter list and a return type, inside the braces. Any value of the type can be called:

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

`(name: string): string` with no member name is the call signature. It says a `Greeter` is something you call with a `string` to get a `string` back, so `greet` is a function and `greet("Ada")` runs it. The shorter `(name: string) => string` describes the same call. The difference is that a call signature sits inside an object type, so the same type can also list named members. That describes a function that also carries properties, such as a `lang` property. That is how you type a function object, and [[functions-as-types]] builds on the pattern.

## Construct signatures: a shape you call with new

A *construct signature* is a call signature with `new` in front. It describes something you call with `new` to get an object back, such as a class or a constructor function:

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

`new (x: number, y: number): Point` means: call this with `new` and two numbers, and get a `Point` back. A class is a value whose type has a construct signature, so the class `P` is assignable to `PointCtor`, and `new Make(3, 4)` builds a `Point`. This is how you type a constructor passed as a parameter, as in "pass me a class to instantiate". [[classes]] covers classes in full. Here the point is that a construct signature is how a shape describes something you can call with `new`.

```quiz
id: mcs-call-vs-construct
question: "What does the `new` in `{ new (x: number): Point }` add compared with `{ (x: number): Point }`?"
options:
  - text: "It describes a value you call with `new` to build an object, so it types a class instead of a plain function"
    correct: true
  - "It makes the signature run faster, because the compiler can skip a check"
  - "It marks the member as readonly, so it cannot be reassigned"
  - "Nothing, because `new` is ignored in a type"
explain: "A call signature such as `(x: number): Point` describes something you call directly. Adding `new` makes it a construct signature, something you call with `new`, which is how you type a class or a constructor you receive as an argument."
```

```mistakes
- **Annotating a method's parameters twice.** In the implementation, `inc(by)` already knows `by` is a `number` from the interface. Repeating the annotation adds noise, and a mismatched one is an error.
- **Confusing a method with a call signature.** `inc(by: number): number` is a named member that holds a function. `(name: string): string` with no name makes the whole object callable.
- **Using a construct signature for a factory.** Use `new (...)` only for something called with `new`. A plain factory function that returns an object needs a call signature.
- **Expecting `this` to always be the object.** Inside a method, `this` is the object the method was called on. Detached or re-bound, `this` can be something else. [[functions]] showed how a `this` parameter catches that, and [[this-prototypes-and-mixins]] covers how `this` is bound.
```

## Practice

```task
id: mcs-callable
title: Type a callable formatter
goal: |
  Work in `~/lab/objects-and-interfaces/methods`. Write `fmt.ts` with an interface `Formatter` holding a call signature that takes a `string` label and a `number` and returns a `string`. Implement it so `money("total", 42)` returns `"total: $42"`, and print that:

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
