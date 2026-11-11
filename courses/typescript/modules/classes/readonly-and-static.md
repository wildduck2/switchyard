---
id: readonly-and-static
title: "readonly and static"
summary: "Two modifiers shape *where* and *when* a class member lives. `readonly` marks a field that may be set once — in its initializer or the constructor — and never reassigned afterward, so `TS2540` catches a later write at compile time. `static` moves a member off the instances and onto the class itself: one shared copy that every instance sees, reached through the class name rather than through `this`. This lesson marks fields `readonly`, builds a shared counter and a helper with `static`, and shows the `TS2576` error you get for reaching a static member through an instance by mistake."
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

A `readonly` field can be assigned in exactly two places — its declaration line, or the constructor — and nowhere else. After the instance is built, the field is fixed, and any later assignment is a compile error. It is the class-field version of writing a value you never mean to change:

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

`TS2540` is the `readonly` wall. The field was given its value on the declaration line, and `c.url = "other"` outside the class tries to change it, which the compiler forbids. Like the visibility modifiers in the access-modifiers lesson, `readonly` is compile-time only — it is erased from the emitted JavaScript, so it protects you while you write, not at runtime. The frozen-at-the-type-level version of this idea, `as const`, lives in [[type-guards-and-assertions]]; `readonly` is its field-on-a-class counterpart.

The useful case is a field set from a constructor argument and then fixed for the object's life — an id, a created-at timestamp, a configuration passed in once:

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

Assigning `this.id = id` inside the constructor is allowed — the constructor is one of the two sanctioned places. After that, `u.id` can be read anywhere but written nowhere. The file compiles clean and prints `7`.

```quiz
id: rs-readonly-where
question: "Where may a `readonly` field be assigned?"
options:
  - text: "In its initializer or in the constructor — nowhere else"
    correct: true
  - "Anywhere, as long as the value is the same"
  - "Only in its initializer, never in the constructor"
  - "In any method of the class"
explain: "A `readonly` field accepts an assignment on its declaration line or inside the constructor. Once the instance exists the field is fixed, and a write from a method or from outside is `TS2540`."
```

## static: one copy on the class

Every field and method you have seen so far belongs to the **instances** — each `new` object gets its own. A `static` member is the opposite: it belongs to the **class itself**. There is one copy, shared by everything, and you reach it through the class name. Use it for state that is common to all instances, or for helpers that do not need an instance at all.

A shared counter is the classic example — give every instance a unique id by bumping one static field:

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

`Widget.count` is one value shared across every `Widget`. The constructor reads and bumps it through the class name — `Widget.count`, never `this.count`, because the counter is not on the instance. Each instance copies the new total into its own `readonly id`. After two `new Widget()` calls, `a.id` is `1`, `b.id` is `2`, and `Widget.count` is `2`. The ids are per-instance and frozen; the count is per-class and shared.

`static` also suits a pure helper and a shared constant — things that belong to the concept the class represents but need no particular instance:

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

`MathHelp.PI` is a `static readonly` — shared and fixed, combining both modifiers. `MathHelp.area` is a `static` method you call without ever writing `new MathHelp()`. Both are reached on the class. You never make an instance, because there is nothing instance-specific here; the class is just a namespace for the constant and the helper.

## Reaching a static through an instance

Because a static member lives on the class and not on instances, reaching it through an instance is an error — and the compiler's message points you straight at the fix:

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
```

`TS2576` — `PI` is not on a `Circle` instance; it is on the `Circle` class. The instance `c` simply does not have it, and the compiler even suggests `Circle.PI`. Keep the rule straight: instance members through `this` or an object, static members through the class name.

```quiz
id: rs-static-access
question: "A class has `static readonly PI = 3.14159`. How do you read it?"
options:
  - text: "Through the class name: `ClassName.PI`"
    correct: true
  - "Through an instance: `new ClassName().PI`"
  - "Through `this.PI` from outside the class"
  - "Either the class name or an instance works"
explain: "A static member belongs to the class, so you reach it as `ClassName.PI`. Reading it off an instance is `TS2576`, because the member is not on instances at all."
```

```mistakes
- **Reassigning a `readonly` field after construction.** It accepts a value only in its initializer or the constructor; a later write is `TS2540`.
- **Trusting `readonly` at runtime.** Like the visibility keywords, it is erased on compile. It guards your code while you write, not the running JavaScript.
- **Reading a static member off an instance.** `instance.staticThing` is `TS2576`. Static members live on the class: use `ClassName.staticThing`.
- **Using `this` for a static member inside a static method.** In a `static` method `this` is the class, so `this.PI` can work, but `ClassName.PI` is clearer and always correct — reach shared state through the class name.
```

## Practice

```task
id: rs-counter
title: A shared instance counter
goal: |
  Work in `~/lab/classes/readonly-and-static`. Write `ticket.ts` with a class `Ticket` that has a `static next = 1` field and a `readonly number` field set in the constructor to the current `Ticket.next`, then bumps `Ticket.next`. Create three tickets and print each one's `number`, space-separated on one line.

  Running it must print exactly:

  ```
  1 2 3
  ```
setup: |
  mkdir -p /home/learner/lab/classes/readonly-and-static
hints:
  - 'The static field is shared: read and bump `Ticket.next` in the constructor.'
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
  Still in `~/lab/classes/readonly-and-static`, write `frozen.ts` with a class `Doc` that has a `readonly title` field set in the constructor from a parameter, create a `new Doc("draft")`, and then try to reassign `doc.title = "final"`.

  Confirm the compiler rejects the reassignment: `tsc --noEmit frozen.ts` must report a `TS2540` error.
setup: |
  mkdir -p /home/learner/lab/classes/readonly-and-static
hints:
  - 'Set `this.title` in the constructor — that assignment is allowed.'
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
