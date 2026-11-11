---
id: construct-signatures
title: Construct signatures
summary: "A class name is two things at once: a *value* — the constructor function you call with `new` — and a *type* — the shape of the instances it makes. When you want to accept a class as an argument and build instances from it, you type that argument with a **construct signature**, `new (args) => Instance`, the `new` keyword marking it constructable rather than merely callable. This lesson writes a construct signature, passes a class as a value through it, reads the `TS7009` error when you `new` something that lacks one, and separates the constructor-value from the instance-type."
minutes: 23
objectives:
  - "Write a construct signature `new (params) => Instance`"
  - "Pass a class as a value to a function typed with a construct signature"
  - "Distinguish a call signature from a construct signature"
  - "Read the `TS7009` error from `new` on a value with no construct signature"
  - "Separate a class used as a value from the same name used as a type"
sources:
  - title: "TypeScript Handbook: Construct Signatures"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#construct-signatures
  - title: "TypeScript Handbook: Generic Classes and the new keyword"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#using-class-types-in-generics
  - title: "MDN: The new operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/new
resources:
  - title: "TypeScript Handbook: Classes"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html
    kind: reference
    note: "The full class chapter, the subject of [[classes]]. Here you only need that a class is a constructable value whose instances have the class type."
  - title: "MDN: classes"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes
    kind: docs
    note: "The runtime side — a class is a special function, so a value that holds a class can be called with `new`. A construct signature is how you type that value."
---

## A constructor is a value you call with new

So far every function type has described something you *call*. But a class is called a different way — with `new` in front — and a plain call signature does not cover that. To type a value you build instances *from*, you write a **construct signature**: the same parameter-list-and-return as a call signature, with `new` in front.

Here a function takes a class as its first argument and builds an instance from it:

```console runnable
$ mkdir -p ~/lab/functions-as-types/construct

$ cd ~/lab/functions-as-types/construct

$ cat > ctor.ts <<'EOF'
class Point {
  x: number
  y: number
  constructor(x: number, y: number) {
    this.x = x
    this.y = y
  }
}
type PointCtor = new (x: number, y: number) => Point
function build(Ctor: PointCtor, a: number, b: number): Point {
  return new Ctor(a, b)
}
const p = build(Point, 2, 3)
console.log(p.x, p.y)
EOF

$ node ctor.ts
2 3
```

`PointCtor` is `new (x: number, y: number) => Point`: a value you can call with `new`, passing two numbers, to get a `Point`. The function `build` takes such a value as `Ctor` and does `new Ctor(a, b)` inside. At the call site you pass `Point` *itself* — the class name, used as a value — and `build(Point, 2, 3)` returns a `Point` whose `x` and `y` are `2` and `3`. The construct signature is what lets `build` accept any class that makes a `Point` this way, not just `Point`.

```quiz
id: ct-new-keyword
question: "What does the `new` in `type Ctor = new (n: number) => Widget` express?"
options:
  - text: "That the value is constructable — you call it with `new` to get a `Widget`, rather than calling it plainly"
    correct: true
  - "That the type is new in this TypeScript version"
  - "That the function returns a fresh object every call, like a factory"
  - "Nothing; `new` is optional decoration"
explain: "A construct signature uses `new` to say the value must be invoked with `new`. Without it you have a call signature `(n: number) => Widget`, which describes a plain function call and cannot be used with `new`."
```

## A class is a value and a type

The call `build(Point, ...)` works because `Point` names two different things, and which one you get depends on where you write it. In a *value* position — passed as an argument, assigned to a variable — `Point` is the constructor function, and it satisfies the construct signature `PointCtor`. In a *type* position — after a colon, inside a type — `Point` is the instance type, the shape `{ x: number; y: number }`. That is why `build` can return `Point` (the type) while receiving `Point` (the value). A class declaration gives you both names for free, and construct signatures are how the value half gets passed around.

## new on something with no construct signature

If you try to `new` a value whose type has no construct signature — an ordinary call signature, say — the compiler stops you with `TS7009`:

```console runnable
$ cat > nonew.ts <<'EOF'
type Factory = (x: number, y: number) => { x: number; y: number }
function build(make: Factory) {
  return new make(1, 2)
}
EOF

$ tsc --noEmit nonew.ts
nonew.ts(3,10): error TS7009: 'new' expression, whose target lacks a construct signature, implicitly has an 'any' type.
```

`Factory` is a plain call signature — a function you call, not construct. Writing `new make(1, 2)` asks to construct it, but its type promises nothing about `new`, so the compiler cannot know what the result would be; `TS7009` reports that the `new` target has no construct signature and the result would be `any`. The fix is to type `make` with a construct signature, `new (x: number, y: number) => ...`, if you really mean to call it with `new` — or to drop the `new` if it is an ordinary factory function you should just call.

```mistakes
- **Using a call signature where you need a construct signature.** `(args) => T` cannot be used with `new` — that is TS7009. If callers will `new` the value, write `new (args) => T`.
- **Passing an instance instead of the class.** A construct signature wants the class *value* (`Point`), not an instance (`new Point(...)`). Pass the name itself.
- **Forgetting abstract classes are not constructable.** An `abstract class` has no usable construct signature — you cannot `new` it — so it does not satisfy `new (...) => T`. Only concrete classes do; [[classes]] covers abstract.
- **Confusing the two meanings of the class name.** `Point` in a value position is the constructor; in a type position it is the instance shape. Mixing them up — returning the value where a type is expected — is a common early error.
```

## Practice

```task
id: ct-build-from-class
title: Build instances through a construct signature
goal: |
  Work in `~/lab/functions-as-types/construct`. Write `make.ts` with a class `Tag` that has a `text: string` field set from a constructor taking a string (use an explicit field and `this.text = text`, not a parameter property). Declare a type `TagCtor = new (text: string) => Tag`, and a function `create(Ctor: TagCtor, text: string): Tag` that returns `new Ctor(text)`. Create a `Tag` with the word `"draft"` and print its text:

  ```
  draft
  ```
setup: |
  mkdir -p /home/learner/lab/functions-as-types/construct
hints:
  - 'Give `Tag` an explicit field: `text: string` and `constructor(text: string) { this.text = text }` — a parameter property will not run under `node`.'
  - 'The construct signature is `type TagCtor = new (text: string) => Tag`.'
  - 'Inside `create`, return `new Ctor(text)`; call `create(Tag, "draft")`.'
checks:
  - name: An instance is built through the construct signature
    run: cd /home/learner/lab/functions-as-types/construct && node make.ts
    expect: 'draft'
  - name: It declares a construct signature with new
    run: cd /home/learner/lab/functions-as-types/construct && grep -Eq 'new \(text' make.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/functions-as-types/construct
  cat > make.ts <<'EOF'
  class Tag {
    text: string
    constructor(text: string) {
      this.text = text
    }
  }
  type TagCtor = new (text: string) => Tag
  function create(Ctor: TagCtor, text: string): Tag {
    return new Ctor(text)
  }
  console.log(create(Tag, "draft").text)
  EOF
  node make.ts
```

```task
id: ct-no-construct
title: Watch new reject a plain function type
goal: |
  Still in `~/lab/functions-as-types/construct`, write `plain.ts` that declares `type Maker = (n: number) => { n: number }` and a function `use(make: Maker)` whose body does `return new make(1)`. Confirm the compiler rejects constructing a plain call signature.

  Run `tsc --noEmit plain.ts` and confirm the error is `TS7009` — the target has no construct signature.
setup: |
  mkdir -p /home/learner/lab/functions-as-types/construct
hints:
  - 'Type `make` with a call signature, not a construct signature: `(n: number) => { n: number }`.'
  - 'The failing line is `return new make(1)` — constructing a plain function type.'
  - 'The error code is TS7009.'
checks:
  - name: Constructing a plain call signature is rejected
    run: cd /home/learner/lab/functions-as-types/construct && tsc --noEmit plain.ts 2>&1 | grep -q 'TS7009' && echo caught
    expect: caught
solution: |
  cd ~/lab/functions-as-types/construct
  cat > plain.ts <<'EOF'
  type Maker = (n: number) => { n: number }
  function use(make: Maker) {
    return new make(1)
  }
  EOF
  tsc --noEmit plain.ts
```
