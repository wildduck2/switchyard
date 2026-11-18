---
id: readonly-and-static
title: "readonly and static"
summary: "`readonly` marks a field that is set in its initializer or the constructor and never reassigned after that, so `TS2540` catches a later write at compile time. `static` moves a member off the instances and onto the class itself, as one shared copy reached through the class name. This lesson marks fields `readonly` and builds a shared counter and a helper with `static`. It also shows the `TS2576` error for reaching a static member through an instance."
minutes: 22
objectives:
  - "Mark a field `readonly` and set it in the constructor"
  - "Read the `TS2540` error from reassigning a `readonly` field"
  - "Put shared state and helpers on the class with `static`"
  - "Reach a static member through the class name, not an instance"
  - "Recognize the `TS2576` error for an instance access to a static member"
sources:
  - title: "TypeScript Handbook: readonly"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#readonly
  - title: "TypeScript Handbook: Static Members"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#static-members
  - title: "MDN: static"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/static
---

## readonly: set once, then frozen

A `readonly` field can be assigned in two places only, its declaration line and the constructor. After the instance is built, the field is fixed, and any later assignment is a compile error. Use it for a class field you never mean to change:

```console runnable
$ mkdir -p ~/lab/classes/readonly-and-static

$ cd ~/lab/classes/readonly-and-static

$ cat > config.ts <<'EOF'
class Config {
  readonly url = "https://api.example.com"
}
const c = new Config()
c.url = "other"
EOF

$ tsc --noEmit config.ts
config.ts(5,3): error TS2540: Cannot assign to 'url' because it is a read-only property.
```

`TS2540` is the `readonly` wall. The field got its value on the declaration line, and `c.url = "other"` outside the class tries to change it, which the compiler forbids. Like the visibility modifiers from the previous lesson, `readonly` is compile-time only. It is erased from the emitted JavaScript, so it protects you while you write and does nothing at runtime. The type-level version of this idea is `as const`, from [[type-guards-and-assertions]], and `readonly` is its counterpart for a field on a class.

The common case is a field set from a constructor argument and then fixed for the object's life, such as an id, a creation time or a configuration passed in once:

```console runnable
$ cat > user.ts <<'EOF'
class User {
  readonly id: number
  constructor(id: number) {
    this.id = id
  }
}
const u = new User(7)
console.log(u.id)
EOF

$ tsc --noEmit user.ts

$ node user.ts
7
```

Assigning `this.id = id` inside the constructor is allowed, because the constructor is one of the two places a `readonly` field accepts a value. It may even assign the field more than once there. After that, `u.id` can be read anywhere and written nowhere. The file compiles without errors and prints `7`.

```quiz
id: rs-readonly-where
question: "Where may a `readonly` field be assigned?"
options:
  - text: "In its initializer or in the constructor, and nowhere else"
    correct: true
  - "Anywhere, as long as the new value equals the old one"
  - "Only in its initializer, never in the constructor"
  - "In any method of the class, but not from outside it"
explain: "A `readonly` field accepts an assignment on its declaration line or inside the constructor. Once the instance exists the field is fixed, and a write from a method or from outside is `TS2540`. Even a subclass constructor cannot assign a parent's `readonly` field."
```

## static: one copy on the class

Every field you have seen so far belongs to an instance, so each `new` object gets its own copy. Methods are shared through the prototype, but you still call them on an instance. A `static` member belongs to the class itself. There is one copy, and you reach it through the class name. Use it for state that is common to all instances, or for helpers that need no instance at all.

A shared counter shows the idea. Give every instance a unique id by bumping one static field:

```console runnable
$ cat > widget.ts <<'EOF'
class Widget {
  static count = 0
  readonly id: number
  constructor() {
    Widget.count += 1
    this.id = Widget.count
  }
}
const a = new Widget()
const b = new Widget()
console.log(a.id, b.id)
console.log(Widget.count)
EOF

$ node widget.ts
1 2
2
```

`Widget.count` is one value shared across every `Widget`. The constructor reads and bumps it through the class name, as `Widget.count` and never `this.count`, because the counter is not on the instance. Each instance copies the new total into its own `readonly id`. After two `new Widget()` calls, `a.id` is `1`, `b.id` is `2` and `Widget.count` is `2`. Each id belongs to one instance and never changes. The count belongs to the class and is shared.

`static` also suits a helper function and a shared constant, which belong to the idea the class represents but need no particular instance:

```console runnable
$ cat > mathhelp.ts <<'EOF'
class MathHelp {
  static readonly PI = 3.14159
  static area(r: number) {
    return MathHelp.PI * r * r
  }
}
console.log(MathHelp.PI)
console.log(MathHelp.area(2))
EOF

$ node mathhelp.ts
3.14159
12.56636
```

`MathHelp.PI` is `static readonly`, so it is shared and fixed at once. `MathHelp.area` is a `static` method you call without ever writing `new MathHelp()`. Both are reached on the class. You never make an instance, because nothing here belongs to one, and the class only groups the constant and the helper. The handbook notes that TypeScript has no static classes because it does not need them. A plain object, or a top-level `const` and function in a module, does the same job.

## Reaching a static through an instance

A static member lives on the class and not on instances, so reaching it through an instance is an error. The compiler's message names the fix:

```console runnable
$ cat > wrong.ts <<'EOF'
class Circle {
  static readonly PI = 3.14159
}
const c = new Circle()
console.log(c.PI)
EOF

$ tsc --noEmit wrong.ts
wrong.ts(5,15): error TS2576: Property 'PI' does not exist on type 'Circle'. Did you mean to access the static member 'Circle.PI' instead?

$ node wrong.ts
undefined
```

`TS2576` says that `PI` is not on a `Circle` instance. It is on the `Circle` class, so the instance `c` does not have it, and the compiler suggests `Circle.PI`. Run the file anyway and `node` prints `undefined`, because the object `c` has no `PI` property. Reach instance members through `this` or an object, and static members through the class name.

```quiz
id: rs-static-access
question: "A class has `static readonly PI = 3.14159`. How do you read it?"
options:
  - text: "Through the class name, as `ClassName.PI`"
    correct: true
  - "Through an instance, as `new ClassName().PI`"
  - "Through `this.PI` inside an instance method"
  - "Through either the class name or an instance, since both see it"
explain: "A static member belongs to the class, so you reach it as `ClassName.PI`. Reading it off an instance, including `this` inside an instance method, is `TS2576`, because the member is not on instances at all."
```

```mistakes
- **Reassigning a `readonly` field after construction.** It accepts a value only in its initializer or the constructor, and a later write is `TS2540`.
- **Trusting `readonly` at runtime.** Like the visibility keywords, it is erased on compile. It guards your code while you write, and the running JavaScript can still overwrite the field.
- **Reading a static member off an instance.** `instance.staticThing` is `TS2576`. Static members live on the class, so use `ClassName.staticThing`.
- **Writing `this.count` for a static in an instance method.** In a constructor or instance method, `this` is the instance, so `this.count` is the same `TS2576` with a hint to use `Widget.count`. Inside a `static` method, `this` is the class itself, so `this.PI` works there. It even follows subclasses, because a subclass that calls the inherited static method passes itself as `this`.
```

## Practice

```task
id: rs-counter
title: A shared instance counter
goal: |
  Work in `~/lab/classes/readonly-and-static`. Write `ticket.ts` with a class `Ticket` that has a `static next = 1` field and a `readonly number` field. The constructor sets `number` to the current `Ticket.next` and then bumps `Ticket.next`. Create three tickets and print their numbers on one line, separated by spaces.

  Running it must print exactly:

  ```
  1 2 3
  ```
setup: |
  mkdir -p /home/learner/lab/classes/readonly-and-static
hints:
  - 'The static field is shared, so read and bump `Ticket.next` in the constructor.'
  - 'Give each instance `readonly number: number` and assign it from `Ticket.next`.'
  - 'No parameter properties here, so `node` runs the file.'
checks:
  - name: It uses a static field and a readonly instance field
    run: cd /home/learner/lab/classes/readonly-and-static && grep -qE 'static next' ticket.ts && grep -qE 'readonly number' ticket.ts && echo ok
    expect: ok
  - name: Three tickets number 1, 2, 3
    run: cd /home/learner/lab/classes/readonly-and-static && node ticket.ts
    expect: "1 2 3"
solution: |
  cd ~/lab/classes/readonly-and-static
  cat > ticket.ts <<'EOF'
  class Ticket {
    static next = 1
    readonly number: number
    constructor() {
      this.number = Ticket.next
      Ticket.next += 1
    }
  }
  const a = new Ticket()
  const b = new Ticket()
  const c = new Ticket()
  console.log(a.number, b.number, c.number)
  EOF
  node ticket.ts
```

```task
id: rs-readonly-caught
title: Prove the readonly wall is enforced
goal: |
  Still in `~/lab/classes/readonly-and-static`, write `frozen.ts` with a class `Doc` whose `readonly title` field is set in the constructor from a parameter. Create a `new Doc("draft")` and then try to reassign `doc.title = "final"`.

  Confirm the compiler rejects the reassignment. `tsc --noEmit frozen.ts` must report a `TS2540` error.
setup: |
  mkdir -p /home/learner/lab/classes/readonly-and-static
hints:
  - 'Set `this.title` in the constructor, where the assignment is allowed.'
  - 'The later `doc.title = "final"` is the one the wall blocks.'
  - 'Grep the compiler output for `TS2540`.'
checks:
  - name: Reassigning the readonly field is a TS2540 error
    run: cd /home/learner/lab/classes/readonly-and-static && tsc --noEmit frozen.ts 2>&1 | grep -q 'TS2540' && echo caught
    expect: caught
solution: |
  cd ~/lab/classes/readonly-and-static
  cat > frozen.ts <<'EOF'
  class Doc {
    readonly title: string
    constructor(title: string) {
      this.title = title
    }
  }
  const doc = new Doc("draft")
  doc.title = "final"
  EOF
  tsc --noEmit frozen.ts 2>&1 | grep 'TS2540'
```
