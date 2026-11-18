---
id: fields-and-constructors
title: "Fields and constructors"
summary: "A class field is a typed property every instance carries, and TypeScript insists that it gets a value. Under strict settings, a field with no initializer and no constructor assignment is the error `TS2564`, because it would hold `undefined` while its type promises something else. This lesson declares typed fields and initializes them three ways, with an inline default, a constructor assignment and a definite assignment `!` for the case where you know more than the compiler. It then covers parameter properties, the shorthand that declares a field and assigns it from a constructor parameter in one step, and why `node` alone refuses to run them."
minutes: 25
objectives:
  - "Declare a typed field and give it an inline initializer"
  - "Assign a field in the constructor and satisfy strict initialization"
  - "Read and fix the `TS2564` strict-initialization error"
  - "Use a parameter property to declare and assign a field in one step"
  - "Explain why `node` cannot run a parameter property but `tsx` can"
sources:
  - title: "TypeScript Handbook: Classes (Fields)"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#fields
  - title: "TypeScript Handbook: Parameter Properties"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#parameter-properties
  - title: "MDN: Classes (Public class fields)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/Public_class_fields
resources:
  - title: "TypeScript Handbook: Classes"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html
    kind: docs
    note: "The chapter this module walks through. This lesson covers its opening sections, on fields, constructors and the `strictPropertyInitialization` rule that makes a field prove it holds a value."
  - title: "MDN: constructor"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/constructor
    kind: reference
    note: "The runtime `constructor` method a class uses to set up each instance. TypeScript adds types to its parameters and the parameter-property shorthand on top."
---

## A field is a typed property

A class is a blueprint for objects. Each *field* is a property every instance will have, and in TypeScript each field has a type. Declare one at the top of the class body with `name: Type`, and you can give it a default value on the same line:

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

`count: number = 0` declares a field typed `number` with the default `0`. Every `Counter` starts at `0`, and `this.count` inside a method reaches the field on the current instance. The `: number` is redundant here, because the compiler would infer `number` from the `= 0`, but it makes the field's type explicit, which helps on a public shape. This file runs under plain `node`, because a typed field with an initializer is erasable. Strip the `: number` and valid JavaScript remains.

## The strict initialization rule

Leave a field with a type but no value, and under strict settings the compiler stops you. An uninitialized field is `undefined` at runtime, so if its type says `string`, the type is wrong and code that trusts it will crash:

```console runnable
$ cat > init.ts <<'EOF'
class User {
  name: string
}
EOF

$ tsc --noEmit --strict init.ts
init.ts(2,3): error TS2564: Property 'name' has no initializer and is not definitely assigned in the constructor.
```

`TS2564` is the `strictPropertyInitialization` check, which is part of `strict`. It says that `name` claims to be a `string` but nothing ever sets it, so an instance would have `name` equal to `undefined` while the type says `string`. There are three ways to resolve it.

The first is an *inline initializer*, like the `= 0` in `Counter`, so `name: string = "guest"` would do. The second is to assign the field in the constructor:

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

The `constructor` runs once when you write `new User("Ada")`, and its parameters are typed like any function's. Assigning `this.name = name` inside it satisfies the compiler. Every path through the constructor sets `name`, so an instance always has it. `tsc --noEmit --strict` prints nothing, and the program prints `Ada`.

```quiz
id: fc-ts2564
question: "Under `--strict`, `class User { name: string }` with no constructor and no initializer gives `TS2564`. Why?"
options:
  - text: "Because the field is typed `string` but nothing sets it, so an instance would hold `undefined` where a `string` is promised"
    correct: true
  - "Because a class field must be declared inside the constructor"
  - "Because a `string` field in a class must be `readonly`"
  - "Because every class needs an explicit `constructor`, even an empty one"
explain: "`strictPropertyInitialization` requires a non-optional field to get a value, through an initializer or a definite assignment in the constructor, so that its declared type holds. An empty constructor would not help, because the field still gets no value."
```

## The definite assignment assertion

Sometimes a field is set before use in a way the compiler cannot see, for example when a framework assigns it, or when an `init` method assigns it and every caller runs `init` first. For that case, the *definite assignment assertion* `!` tells the compiler to trust you:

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

`value!: string` turns off the `TS2564` check for that field. The `!` is a promise that the value is assigned before anyone reads it. It is the same kind of promise as the non-null assertion from [[type-guards-and-assertions]], where the compiler emits no check and takes your word. If you are wrong and read `value` before `init` runs, you get `undefined`, and a crash soon after. Use `!` only when you cannot write the initialization in a way the compiler follows, because an inline default or a constructor assignment is always safer.

## Parameter properties: declare and assign at once

A constructor that only copies its parameters into fields, as in `this.x = x; this.y = y`, is common enough that TypeScript gives it a shorthand. Put `public`, `private`, `protected` or `readonly` on a constructor parameter, and TypeScript declares a field of that name and assigns it for you:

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

The constructor body is empty, yet `p.x` is `3` and `p.y` is `4`. `public x: number` in the parameter list did three jobs. It declared a `public` field `x` of type `number`, accepted a constructor argument `x` and assigned the argument to the field. The class is equivalent to writing the two fields and the assignments `this.x = x` and `this.y = y` by hand, and the compiler expands it to that. Access modifiers get their own lesson next, so this one stays on the shorthand.

The command is `tsx point.ts` and not `node point.ts`, and the next section shows why.

## Why node refuses a parameter property

A parameter property is not erasable. Strip the types out of `constructor(public x: number)` and you are stuck. Keep `public` and the code is not valid JavaScript. Remove it and the field is never assigned. The field declaration and the assignment have to be generated, and Node's built-in type stripping only removes types, so it refuses the file:

```console runnable
$ node point.ts
```
```text
SyntaxError [ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX]: TypeScript parameter property is not supported in strip-only mode
```

This is the same rule you met in [[running-typescript]] for enums. `node file.ts` runs only erasable syntax, while `tsx` does a full transform and handles the rest. Compile with `tsc` and the generated JavaScript shows what the shorthand expands to:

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

The two fields and two assignments the shorthand stood for are right there in the output. That is why plain stripping cannot handle a parameter property and why `tsx` or a real compile can. Parameter properties are convenient and widely used, but a file that has one does not run under bare `node`. Use `tsx`, or compile first.

If a project runs its files with plain `node`, the compiler can catch this before Node does. The `erasableSyntaxOnly` flag from [[enums-and-const]] reports every parameter property:

```console runnable
$ tsc --noEmit --erasableSyntaxOnly point.ts
point.ts(2,15): error TS1294: This syntax is not allowed when 'erasableSyntaxOnly' is enabled.
point.ts(2,33): error TS1294: This syntax is not allowed when 'erasableSyntaxOnly' is enabled.
```

`TS1294` points at `public x` and `public y`, columns 15 and 33 of line 2. With the flag in a project's `tsconfig.json`, a parameter property fails the type check, so it never reaches `node`.

```quiz
id: fc-param-prop
question: "`node point.ts` fails with `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` on `constructor(public x: number)`, but `tsx point.ts` runs it. Why?"
options:
  - text: "Because a parameter property generates a field and an assignment, which stripping cannot invent, and `tsx` transforms the code while `node` only erases types"
    correct: true
  - "Because `tsx` is a newer version of `node` with more syntax support"
  - "Because the constructor has a syntax error that `tsx` tolerates"
  - "Because `node` cannot run any class, and only `tsx` can"
explain: "A parameter property is not erasable. Removing the types does not produce the field declaration and the `this.x = x` assignment it stands for. Node's strip-only mode cannot generate them, and `tsx` transforms the code, so it can."
```

```mistakes
- **Expecting an uninitialized field to be fine under strict.** `name: string` with nothing setting it is `TS2564`. Give it an initializer or assign it in the constructor, and use `name!: string` only when neither is possible.
- **Using `!` by habit to silence `TS2564`.** The definite assignment assertion turns off the check, and the protection goes with it. Prefer a real initializer or a constructor assignment, and use `!` only when the compiler cannot see the assignment.
- **Running a parameter property with `node`.** It is syntax that cannot be erased, so `node file.ts` throws `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`. Use `tsx`, or compile with `tsc` and run the `.js`.
- **Forgetting `this.`** Inside a method or constructor, the field is `this.count`. A bare `count` refers to a variable and not to the field.
```

## Practice

```task
id: fc-rectangle
title: A rectangle with a constructor
goal: |
  Work in `~/lab/classes/fields-and-constructors`. Write `rect.ts` with a class `Rectangle` that has two `number` fields, `width` and `height`, assigned from constructor parameters. Use plain fields and `this.` assignments, because the file has to run under `node`. Add a method `area()` that returns `width * height`.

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
  Still in `~/lab/classes/fields-and-constructors`, write `point.ts` with a class `Point` that uses parameter properties, `constructor(public x: number, public y: number) {}`, and a method `sum()` that returns `x + y`.

  Create a `new Point(3, 4)` and print its sum. Because a parameter property is non-erasable, run it with `tsx`. The output must be exactly:

  ```
  7
  ```
setup: |
  mkdir -p /home/learner/lab/classes/fields-and-constructors
hints:
  - 'Put `public` on each constructor parameter to declare and assign the field in one step.'
  - 'The constructor body can be empty `{}`.'
  - 'Run it with `tsx point.ts`, because `node` cannot strip a parameter property.'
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
