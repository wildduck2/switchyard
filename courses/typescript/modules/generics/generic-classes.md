---
id: generic-classes
title: Generic classes
summary: "A class can take a type parameter just like a function or an interface, so one class definition becomes a whole family of typed containers — a `Stack<number>`, a `Stack<string>`, a `Stack` of anything. This lesson builds a typed stack, reads the generic class back in a declaration file, sees the type argument inferred from a constructor argument, gives a method its own type parameter, and meets the one place a class type parameter is forbidden: a static member."
minutes: 25
objectives:
  - "Declare a generic class `Stack<T>` with typed fields and methods"
  - "Create an instance with an explicit type argument, like `new Stack<number>()`"
  - "Let the type argument be inferred from a constructor argument"
  - "Give a method its own type parameter, separate from the class's"
  - "Know that a static member cannot reference the class type parameter"
sources:
  - title: "TypeScript Handbook: Generic Classes"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-classes
  - title: "TypeScript Handbook: Type Parameters in classes"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#type-parameters
  - title: "MDN: Array.prototype.shift()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/shift
resources:
  - title: "TypeScript Handbook: Classes"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html
    kind: docs
    note: "The full classes chapter, covered in [[classes]]. A generic class adds a type parameter to everything that chapter describes — fields, methods, accessors."
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: reference
    note: "The generics chapter. Generic classes are its third form, after generic functions and generic types."
---

## A class over any element type

A container class — a stack, a queue, a linked list — holds values but should not care what *kind* of value. A type parameter on the class expresses exactly that: `Stack<T>` is a stack of `T`, and every method speaks in terms of `T`.

```console runnable
$ mkdir -p ~/lab/generics

$ cd ~/lab/generics

$ cat > stack.ts <<'EOF'
class Stack<T> {
  private items: T[] = []

  push(item: T): void {
    this.items.push(item)
  }

  pop(): T | undefined {
    return this.items.pop()
  }

  get size(): number {
    return this.items.length
  }
}

const numbers = new Stack<number>()
numbers.push(10)
numbers.push(20)
console.log(numbers.pop())
console.log(numbers.size)

const words = new Stack<string>()
words.push("a")
words.push("b")
console.log(words.pop())
EOF

$ tsc --declaration --emitDeclarationOnly stack.ts

$ cat stack.d.ts
declare class Stack<T> {
    private items;
    push(item: T): void;
    pop(): T | undefined;
    get size(): number;
}
declare const numbers: Stack<number>;
declare const words: Stack<string>;
```

The class parameter `T` is in scope for the whole class body: the field `items` is `T[]`, `push` takes a `T`, `pop` returns `T | undefined`. Writing `new Stack<number>()` fixes `T` to `number` for that instance, so `numbers.push("x")` would be rejected — the stack is a number stack. A separate `new Stack<string>()` is a string stack. Run it:

```console runnable
$ node stack.ts
20
1
b
```

Three lines: `numbers.pop()` returns the last value pushed to the number stack (`20`), `numbers.size` is `1` because `pop` removed one of the two, and `words.pop()` returns `b` from the independent string stack. Generics erase, so a generic class runs as a plain class with no extra runtime machinery.

```quiz
id: gc-scope
question: "In `class Stack<T>`, where can the type parameter `T` be used?"
options:
  - text: "Anywhere in the class body — field types, method parameters, return types"
    correct: true
  - "Only in the constructor"
  - "Only in method return types"
  - "Only on static members"
explain: "A class type parameter is in scope for the whole class body: field types, method parameter and return types, accessors. The one exception is a static member, which belongs to the class itself rather than an instance and cannot see `T`."
```

## The type argument can be inferred

You wrote `new Stack<number>()` explicitly because the constructor takes no argument — there is nothing for the compiler to read `T` from. When the constructor *does* take an argument typed `T`, the compiler infers the type parameter from it, the same way a function call does. Here a `Wrapper` is built from a value, and a method carries its own type parameter:

```console runnable
$ cat > wrapper.ts <<'EOF'
class Wrapper<T> {
  value: T
  constructor(value: T) {
    this.value = value
  }
  map<U>(fn: (value: T) => U): Wrapper<U> {
    return new Wrapper(fn(this.value))
  }
}

const w = new Wrapper(42)
const label = w.map((n) => `#${n}`)
console.log(w.value)
console.log(label.value)
EOF

$ tsc --declaration --emitDeclarationOnly wrapper.ts

$ cat wrapper.d.ts
declare class Wrapper<T> {
    value: T;
    constructor(value: T);
    map<U>(fn: (value: T) => U): Wrapper<U>;
}
declare const w: Wrapper<number>;
declare const label: Wrapper<string>;
```

`new Wrapper(42)` infers `T` as `number` from the argument — no `<number>` needed, and the declaration confirms `w` is `Wrapper<number>`. The `map` method declares its *own* type parameter `U`: it takes a function from `T` to `U` and returns a `Wrapper<U>`. Calling `w.map(n => \`#${n}\`)` infers `U` as `string`, so `label` is `Wrapper<string>`. A class parameter and a method parameter are independent — `T` is fixed per instance, `U` is fresh per call.

```console runnable
$ node wrapper.ts
42
#42
```

## Static members cannot see the type parameter

A class type parameter belongs to each *instance*, not to the class itself. A `static` member belongs to the class — there is only one, shared across every instance, so it cannot depend on a per-instance `T`. The compiler rejects the attempt:

```console runnable
$ cat > staticparam.ts <<'EOF'
class Box<T> {
  value: T
  constructor(value: T) {
    this.value = value
  }
  static empty: T
}
EOF

$ tsc --noEmit staticparam.ts
staticparam.ts(6,10): error TS2302: Static members cannot reference class type parameters.
```

`TS2302` is the compiler pointing out the contradiction: `static empty: T` would need one type `T` for the whole class, but `T` differs for every instance — `Box<number>` and `Box<string>` share the same single static member, so which `T` would it be? There is no answer, so it is forbidden. Static members must use concrete types, or their own generic method signatures, never the class parameter.

```mistakes
- **Writing the type argument when the constructor can infer it.** `new Wrapper<number>(42)` is redundant — the argument `42` already fixes `T`. Write `new Stack<number>()` only when there is no argument to read from.
- **Putting the class type parameter on a static member.** `static x: T` is TS2302. Statics belong to the class, not an instance, and cannot see a per-instance `T`.
- **Confusing a class parameter with a method parameter.** `T` on `class Wrapper<T>` is fixed when you build the instance; `U` on `map<U>` is chosen fresh at each call. They are different scopes.
- **Expecting the generic to exist at runtime.** `Stack<number>` and `Stack<string>` compile to the *same* class; the `<number>` is erased. You cannot ask an instance which `T` it was built with.
```

## Practice

```task
id: gc-queue
title: A typed queue
goal: |
  Work in `~/lab/generics`. Write `queue.ts` with a generic class `Queue<T>` backed by a private `T[]`, with `enqueue(item: T): void`, `dequeue(): T | undefined` (remove from the front with `shift`), and a `get length(): number`. Build a `Queue<string>`, enqueue `"a"` then `"b"`, dequeue once, and print the dequeued value and the length:

  ```
  a
  1
  ```
setup: |
  mkdir -p /home/learner/lab/generics
hints:
  - 'Back it with `private items: T[] = []`.'
  - '`dequeue` takes from the front: `return this.items.shift()`.'
  - 'Create it with an explicit argument: `new Queue<string>()`.'
checks:
  - name: The queue dequeues from the front and reports its length
    run: cd /home/learner/lab/generics && node queue.ts
    expect: |
      a
      1
  - name: The class is generic over its element type
    run: cd /home/learner/lab/generics && tsc --declaration --emitDeclarationOnly queue.ts && grep -q 'class Queue<T>' queue.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/generics
  cat > queue.ts <<'EOF'
  class Queue<T> {
    private items: T[] = []

    enqueue(item: T): void {
      this.items.push(item)
    }

    dequeue(): T | undefined {
      return this.items.shift()
    }

    get length(): number {
      return this.items.length
    }
  }

  const q = new Queue<string>()
  q.enqueue("a")
  q.enqueue("b")
  console.log(q.dequeue())
  console.log(q.length)
  EOF
  node queue.ts
  tsc --declaration --emitDeclarationOnly queue.ts
```

```task
id: gc-static-ref
title: Watch a static member reject the class parameter
goal: |
  Still in `~/lab/generics`, write `cell.ts` with a generic class `Cell<T>` that has a `value: T` set in the constructor, and a `static last: T`. Confirm the compiler rejects the static member.

  Run `tsc --noEmit cell.ts` and confirm the error is `TS2302`.
setup: |
  mkdir -p /home/learner/lab/generics
hints:
  - 'Give the class a normal `value: T` and set it in the constructor.'
  - 'Add `static last: T` — that is the line that fails.'
  - 'The error code is TS2302.'
checks:
  - name: The static member referencing the class parameter is rejected
    run: cd /home/learner/lab/generics && tsc --noEmit cell.ts 2>&1 | grep -q 'TS2302' && echo caught
    expect: caught
solution: |
  cd ~/lab/generics
  cat > cell.ts <<'EOF'
  class Cell<T> {
    value: T
    constructor(value: T) {
      this.value = value
    }
    static last: T
  }
  EOF
  tsc --noEmit cell.ts
```
