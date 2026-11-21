---
id: generic-classes
title: Generic classes
summary: "A class can take a type parameter like a function or an interface, so one class definition covers a whole family of typed containers, such as `Stack<number>` and `Stack<string>`. This lesson builds a typed stack, reads the generic class back in a declaration file, infers the type argument from a constructor argument, gives a method its own type parameter and shows the one place a class type parameter is not allowed, a static member."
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
    note: "The full classes chapter, which [[classes]] covers. A generic class adds a type parameter to everything that chapter describes, such as fields, methods and accessors."
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: reference
    note: "The generics chapter. Generic classes are its third form, after generic functions and generic types."
---

## A class over any element type

A container class, such as a stack, a queue or a linked list, holds values without caring what kind they are. A type parameter on the class says so. `Stack<T>` is a stack of `T`, and every method is written in terms of `T`:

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

The class parameter `T` is in scope across the class body. The field `items` is `T[]`, `push` takes a `T` and `pop` returns `T | undefined`. Writing `new Stack<number>()` fixes `T` to `number` for that instance, so `numbers.push("x")` would fail with `TS2345`, and a separate `new Stack<string>()` is a string stack. The declaration file leaves out the type of the private `items` field, because no code outside the class can use it. Run the file:

```console runnable
$ node stack.ts
20
1
b
```

`numbers.pop()` returns the last value pushed onto the number stack, `20`. `numbers.size` is `1` because `pop` removed one of the two, and `words.pop()` returns `b` from the separate string stack. The type parameter is erased, so a generic class runs as a plain class.

```quiz
id: gc-scope
question: "In `class Stack<T>`, where can the type parameter `T` be used?"
options:
  - text: "In field types, method parameters and return types, anywhere except static members"
    correct: true
  - "Only in the constructor and the fields it sets"
  - "Only in method signatures, not in field types"
  - "Everywhere in the class, static members included"
explain: "A class type parameter is in scope on the instance side of the class, which covers fields, methods, accessors and the constructor. The exception is a static member, which belongs to the class itself and cannot see `T`."
```

## The type argument can be inferred

The stack examples write `new Stack<number>()` because the constructor takes no argument, so there is nothing to infer `T` from, and `new Stack()` alone would make a `Stack<unknown>`. When the constructor takes an argument of type `T`, the compiler infers the type parameter from it, as it does for a function call. Here a `Wrapper` is built from a value, and a method has its own type parameter:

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

`new Wrapper(42)` infers `T` as `number` from the argument, and the declaration confirms that `w` is `Wrapper<number>`. The `map` method declares its own type parameter `U`. It takes a function from `T` to `U` and returns a `Wrapper<U>`. The call `` w.map((n) => `#${n}`) `` infers `U` as `string`, so `label` is `Wrapper<string>`. The two parameters are independent, because `T` is fixed for each instance and `U` is chosen again at each call.

```console runnable
$ node wrapper.ts
42
#42
```

## Static members cannot see the type parameter

A class type parameter belongs to each instance. A `static` member belongs to the class itself, and there is only one of it, shared by every instance, so it cannot depend on a per-instance `T`. The compiler rejects the attempt:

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
staticparam.ts(6,17): error TS2302: Static members cannot reference class type parameters.
```

`static empty: T` would need one `T` for the whole class, but `T` can differ for every instance. `Box<number>` and `Box<string>` share the one static `empty`, and no single `T` fits both, so the compiler reports `TS2302`. A static member can use a concrete type instead, or a static method can declare its own type parameter, as in `static of<U>(value: U): Box<U>`.

```mistakes
- **Writing the type argument when the constructor can infer it.** The argument `42` already fixes `T`, so `new Wrapper<number>(42)` repeats it. Write the type argument, as in `new Stack<number>()`, when there is no argument to read from.
- **Putting the class type parameter on a static member.** `static x: T` is TS2302. A static belongs to the class, not to an instance, so it cannot see a per-instance `T`.
- **Confusing a class parameter with a method parameter.** `T` on `class Wrapper<T>` is fixed when you build the instance, and `U` on `map<U>` is chosen again at each call.
- **Expecting the generic to exist at runtime.** `Stack<number>` and `Stack<string>` compile to the same class, and the `<number>` is erased. You cannot ask an instance which `T` it was built with.
```

## Practice

```task
id: gc-queue
title: A typed queue
goal: |
  Work in `~/lab/generics`. Write `queue.ts` with a generic class `Queue<T>` backed by a private `T[]`. Give it `enqueue(item: T): void`, a `dequeue(): T | undefined` that removes from the front with `shift` and a `get length(): number` accessor. Build a `Queue<string>`, enqueue `"a"` then `"b"`, dequeue once and print the dequeued value and the length:

  ```
  a
  1
  ```
setup: |
  mkdir -p /home/learner/lab/generics
hints:
  - 'Back it with `private items: T[] = []`.'
  - '`dequeue` takes from the front: `return this.items.shift()`.'
  - 'Create it with an explicit type argument, `new Queue<string>()`.'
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
  Still in `~/lab/generics`, write `cell.ts` with a generic class `Cell<T>` that has a `value: T` set in the constructor and a `static last: T`. The compiler should reject the static member.

  Run `tsc --noEmit cell.ts` and confirm the error is `TS2302`.
setup: |
  mkdir -p /home/learner/lab/generics
hints:
  - 'Give the class a normal `value: T` and set it in the constructor.'
  - 'Add `static last: T`. That is the line that fails.'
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
