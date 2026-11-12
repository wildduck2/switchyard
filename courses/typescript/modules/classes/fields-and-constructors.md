---
id: fields-and-constructors
title: "Fields and constructors"
summary: "A class field is a typed property every instance carries, and TypeScript insists it actually gets a value: under strict settings a field with no initializer and no constructor assignment is the error `TS2564`, because an uninitialized field is a `undefined` waiting to crash. This lesson declares typed fields, initializes them three ways — an inline default, a constructor assignment, and a definite-assignment `!` for the case you know better than the compiler — and then meets parameter properties, the shorthand that declares a field and assigns it from a constructor parameter in one stroke, along with the reason `node` alone refuses to run them."
minutes: 25
objectives:
  - "Declare a typed field and give it an inline initializer"
  - "Assign a field in the constructor and satisfy strict initialization"
  - "Read and fix the `TS2564` strict-initialization error"
  - "Use a parameter property to declare and assign a field in one step"
  - "Explain why `node` cannot run a parameter property but `tsx` can"
sources:
  - title: "TypeScript Handbook: Classes — Fields"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#fields
  - title: "TypeScript Handbook: Parameter Properties"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#parameter-properties
  - title: "MDN: Classes — Public class fields"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/Public_class_fields
resources:
  - title: "TypeScript Handbook: Classes"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html
    kind: docs
    note: "The whole chapter this module walks through. This lesson is its opening — fields, constructors and the `strictPropertyInitialization` rule that makes a field prove it holds a value."
  - title: "MDN: constructor"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/constructor
    kind: reference
    note: "The runtime `constructor` method a class uses to set up each instance. TypeScript adds types to its parameters and the parameter-property shorthand on top."
---

## A field is a typed property

A class is a blueprint for objects. Each **field** is a property every instance will have, and in TypeScript each field has a type. Declare one at the top of the class body with `name: Type`, and you can give it a default value right there:

```console runnable
$ mkdir -p ~/lab/classes/fields-and-constructors

$ cd ~/lab/classes/fields-and-constructors

$ cat > counter.ts <<'EOF'
class Counter {
  count: number = 0
  bump() {
    this.count += 1
    return this.count
  }
}
const c = new Counter()
console.log(c.bump())
console.log(c.bump())
EOF

$ node counter.ts
1
2
```

`count: number = 0` declares a field typed `number` with the default `0`. Every `Counter` starts at `0`, and `this.count` inside a method reaches the field on the current instance. The `: number` is redundant here — the compiler would infer `number` from the `= 0` — but writing it makes the field's type explicit, which is worth it on a public shape. This file runs under plain `node`, because a typed field with an initializer is erasable: strip the `: number` and valid JavaScript remains.

## The strict initialization rule

Leave a field with a type but no value, and under strict settings the compiler stops you. An uninitialized field is `undefined` at runtime, and if its type says `string` that is a lie waiting to crash:

```console runnable
$ cat > init.ts <<'EOF'
class User {
  name: string
}
EOF

$ tsc --noEmit --strict init.ts
init.ts(2,3): error TS2564: Property 'name' has no initializer and is not definitely assigned in the constructor.
```

`TS2564` is the `strictPropertyInitialization` check, which rides along with `--strict`. It says: `name` claims to be a `string`, but nothing ever sets it, so an instance would have `name` equal to `undefined` while the type insists it is a `string`. The compiler refuses the contradiction. There are three honest ways to resolve it.

The first is an **inline initializer**, as `Counter` used: `name: string = "guest"`. The second is to **assign it in the constructor**:

```console runnable
$ cat > ctor.ts <<'EOF'
class User {
  name: string
  constructor(name: string) {
    this.name = name
  }
}
const u = new User("Ada")
console.log(u.name)
EOF

$ tsc --noEmit --strict ctor.ts

$ node ctor.ts
Ada
```

The `constructor` runs once when you write `new User("Ada")`, and its parameters are typed like any function's. Assigning `this.name = name` inside it satisfies the compiler: every path through the constructor sets `name`, so an instance always has it. `tsc --noEmit --strict` is silent, and the program prints `Ada`.

```quiz
id: fc-ts2564
question: "Under `--strict`, `class User { name: string }` with no constructor and no initializer gives `TS2564`. Why?"
options:
  - text: "The field is typed `string` but nothing sets it, so an instance would hold `undefined` where a `string` is promised"
    correct: true
  - "A class field must always have a type annotation"
  - "`string` fields must be `readonly`"
  - "The class needs an explicit `constructor`, even an empty one"
explain: "`strictPropertyInitialization` requires that a non-optional field actually receive a value — through an initializer or a definite constructor assignment — so its declared type is not a lie. An empty constructor would not help; the field still gets no value."
```

## When you know better: the definite assignment assertion

Sometimes a field really is set before use, but not in a way the compiler can see — a framework assigns it, or a helper the constructor calls does. For that, the **definite assignment assertion** `!` tells the compiler to trust you:

```console runnable
$ cat > late.ts <<'EOF'
class Form {
  value!: string
  init() {
    this.value = "ready"
  }
}
const f = new Form()
f.init()
console.log(f.value)
EOF

$ tsc --noEmit --strict late.ts

$ node late.ts
ready
```

`value!: string` drops the `TS2564` check for that field — the `!` is a promise that the value is assigned before anyone reads it. It is the same kind of promise as the non-null assertion from [[type-guards-and-assertions]]: the compiler emits no check and takes your word. If you are wrong and read `value` before `init` runs, you get `undefined` and, soon after, a runtime crash. Reach for `!` only when you genuinely cannot express the initialization in a way the compiler follows; an inline default or a constructor assignment is always safer.

## Parameter properties: declare and assign at once

A constructor that only copies its parameters into fields — `this.x = x; this.y = y` — is such a common chore that TypeScript gives it a shorthand. Put an access modifier (`public`, `private`, `protected`, or `readonly`) on a constructor parameter, and TypeScript declares a field of that name and assigns it for you:

```console runnable
$ cat > point.ts <<'EOF'
class Point {
  constructor(public x: number, public y: number) {}
}
const p = new Point(3, 4)
console.log(p.x, p.y)
EOF

$ tsx point.ts
3 4
```

The constructor body is empty, yet `p.x` is `3` and `p.y` is `4`. `public x: number` in the parameter list did three jobs at once: it declared a `public` field `x` of type `number`, accepted a constructor argument `x`, and assigned the argument to the field. The class is the exact equivalent of writing the two fields and two `this.x = x` lines by hand — the compiler expands it to precisely that. Access modifiers get their own lesson next; here the point is the shorthand itself.

Notice the command: `tsx point.ts`, not `node point.ts`. That is not a style choice.

## Why node refuses a parameter property

A parameter property is **not erasable**. Stripping the types out of `constructor(public x: number)` would leave `constructor(public x)`, which is not valid JavaScript — the field declaration and the assignment have to be *generated*, not merely erased. Node's built-in type stripping only erases; it does not transform. So it refuses:

```console runnable
$ node point.ts
```
```text
SyntaxError [ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX]: TypeScript parameter property is not supported in strip-only mode
```

This is the same rule you met in [[running-typescript]] for enums: `node file.ts` runs only erasable syntax, while `tsx` does a full transform and handles the rest. Compile with `tsc` and the generated JavaScript shows what the shorthand expands to:

```console runnable
$ tsc --target es2022 point.ts

$ cat point.js
"use strict";
class Point {
    x;
    y;
    constructor(x, y) {
        this.x = x;
        this.y = y;
    }
}
const p = new Point(3, 4);
console.log(p.x, p.y);
```

The two fields and two assignments the shorthand stood for are right there in the output. That is why plain stripping cannot handle it and why `tsx` or a real compile can. The rule of thumb: a parameter property is convenient and widely used, but a file that has one does not run under bare `node` — reach for `tsx`, or compile first.

```quiz
id: fc-param-prop
question: "`node point.ts` fails with `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` on `constructor(public x: number)`, but `tsx point.ts` runs it. Why?"
options:
  - text: "A parameter property generates a field and an assignment, which stripping cannot invent; `tsx` does a full transform, `node` only erases"
    correct: true
  - "`tsx` is a newer version of `node`"
  - "The constructor had a syntax error `tsx` tolerates"
  - "`node` cannot run any class, only `tsx` can"
explain: "A parameter property is non-erasable: removing the types does not produce the field declaration and the `this.x = x` assignment it stands for. Node's strip-only mode cannot generate them; `tsx` transforms the code and can."
```

```mistakes
- **Expecting an uninitialized field to be fine under strict.** `name: string` with nothing setting it is `TS2564`. Give it an initializer, assign it in the constructor, or — only when you truly must — use `name!: string`.
- **Reaching for `!` to silence `TS2564` by habit.** The definite assignment assertion disables the check and the runtime protection with it. Prefer a real initializer or constructor assignment; use `!` only when the assignment is genuinely invisible to the compiler.
- **Running a parameter property with `node`.** It is non-erasable syntax; `node file.ts` throws `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`. Use `tsx`, or compile with `tsc` and run the `.js`.
- **Forgetting `this.`** Inside a method or constructor, a field is `this.count`, not `count`. A bare `count` refers to a variable, not the field.
```

## Practice

```task
id: fc-rectangle
title: A rectangle with a constructor
goal: |
  Work in `~/lab/classes/fields-and-constructors`. Write `rect.ts` with a class `Rectangle` that has two `number` fields, `width` and `height`, assigned from constructor parameters (use plain fields and `this.` assignment, not parameter properties). Add a method `area()` that returns `width * height`.

  Create a `new Rectangle(4, 5)` and print its area. The file must type-check under `--strict`, and running it with `node` must print exactly:

  ```
  20
  ```
setup: |
  mkdir -p /home/learner/lab/classes/fields-and-constructors
hints:
  - 'Declare `width: number` and `height: number`, then assign both in the constructor.'
  - 'Plain fields assigned in the constructor are erasable, so `node` runs the file.'
  - '`area()` returns `this.width * this.height`.'
checks:
  - name: The file type-checks under strict
    run: cd /home/learner/lab/classes/fields-and-constructors && tsc --noEmit --strict rect.ts && echo clean
    expect: clean
  - name: It prints the area
    run: cd /home/learner/lab/classes/fields-and-constructors && node rect.ts
    expect: "20"
solution: |
  cd ~/lab/classes/fields-and-constructors
  cat > rect.ts <<'EOF'
  class Rectangle {
    width: number
    height: number
    constructor(width: number, height: number) {
      this.width = width
      this.height = height
    }
    area(): number {
      return this.width * this.height
    }
  }
  const r = new Rectangle(4, 5)
  console.log(r.area())
  EOF
  tsc --noEmit --strict rect.ts
  node rect.ts
```

```task
id: fc-param-property
title: The same class with a parameter property
goal: |
  Still in `~/lab/classes/fields-and-constructors`, write `point.ts` with a class `Point` that uses **parameter properties** — `constructor(public x: number, public y: number) {}` — and a method `sum()` returning `x + y`.

  Create a `new Point(3, 4)` and print its sum. Because a parameter property is non-erasable, run it with `tsx`. The output must be exactly:

  ```
  7
  ```
setup: |
  mkdir -p /home/learner/lab/classes/fields-and-constructors
hints:
  - 'Put `public` on each constructor parameter to declare and assign the field in one step.'
  - 'The constructor body can be empty `{}`.'
  - 'Run with `tsx point.ts`, not `node` — a parameter property cannot be stripped.'
checks:
  - name: It uses a parameter property
    run: cd /home/learner/lab/classes/fields-and-constructors && grep -qE 'constructor\(public' point.ts && echo ok
    expect: ok
  - name: Running it with tsx prints the sum
    run: cd /home/learner/lab/classes/fields-and-constructors && tsx point.ts
    expect: "7"
solution: |
  cd ~/lab/classes/fields-and-constructors
  cat > point.ts <<'EOF'
  class Point {
    constructor(public x: number, public y: number) {}
    sum(): number {
      return this.x + this.y
    }
  }
  const p = new Point(3, 4)
  console.log(p.sum())
  EOF
  tsx point.ts
```
