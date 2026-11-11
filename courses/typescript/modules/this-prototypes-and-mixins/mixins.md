---
id: mixins
title: "Mixins"
summary: "A mixin is a function that takes a base class and returns a new class extending it with extra members — a way to compose behaviour from several sources when single inheritance only lets a class extend one parent. TypeScript types the pattern with a `Constructor` helper type (`new (...args: any[]) => T`) and a generic base parameter, so the returned class carries every mixed-in member with full type-checking. This lesson builds a `Constructor` helper, writes two mixins, stacks them onto a base class, and uses a constrained `Constructor<{...}>` to require that the base already has the members a mixin depends on."
minutes: 27
objectives:
  - "Define the `Constructor<T>` helper type for a class constructor"
  - "Write a mixin as a function from a base class to an extended class"
  - "Stack several mixins onto one base class"
  - "Constrain a mixin to a base that already has required members"
  - "Read the `TS2345` error when a base is missing a required member"
sources:
  - title: "TypeScript Handbook: Mixins"
    url: https://www.typescriptlang.org/docs/handbook/mixins.html
  - title: "MDN: Mix-ins"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes#mix-ins
  - title: "TypeScript Handbook: Generic Constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
resources:
  - title: "TypeScript Handbook: class expressions"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#class-expressions
    kind: docs
    note: "A mixin returns an anonymous `class extends Base {}` — a class expression. This is the reference for the unnamed-class syntax at the heart of the pattern."
  - title: "MDN: new operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/new
    kind: reference
    note: "The construct signature `new (...args) => T` that the `Constructor` helper type describes — what it means for a value to be callable with `new`."
---

## Why mixins

A class can `extend` only one parent. When a type needs behaviour from several independent sources — say, "it can be serialized" *and* "it can be greeted" — single inheritance forces you to pick one and copy the rest. A **mixin** sidesteps that: it is a function that takes a base class and returns a subclass with extra members bolted on. Because the base is a parameter, you can feed the output of one mixin into the next and stack them. The pattern rests on one helper type that describes "a thing you can call with `new`":

```console runnable
$ cd ~/lab/this-prototypes-and-mixins

$ cat > mixin.ts <<'EOF'
type Constructor<T = {}> = new (...args: any[]) => T

class Animal {
  constructor(public name: string) {}
}

// a mixin that adds independent behaviour
function Serializable<TBase extends Constructor>(Base: TBase) {
  return class extends Base {
    serialize() {
      return JSON.stringify(this)
    }
  }
}

// a mixin that needs the base to have a name
function Greetable<TBase extends Constructor<{ name: string }>>(Base: TBase) {
  return class extends Base {
    greet() {
      return "hi " + this.name
    }
  }
}

const Fancy = Greetable(Serializable(Animal))
const a = new Fancy("Ada")
console.log(a.greet())
console.log(a.serialize())
EOF

$ tsx mixin.ts
hi Ada
{"name":"Ada"}
```

`Constructor<T>` is the key type: `new (...args: any[]) => T` means "anything you can call with `new` and any arguments, producing a `T`." Each mixin is generic over `TBase extends Constructor`, takes a `Base` class, and returns `class extends Base { … }` — an anonymous class expression that keeps everything the base had and adds its own method. `Serializable` adds `serialize`; `Greetable` adds `greet`. `Greetable(Serializable(Animal))` stacks them: the result `Fancy` is a class with `name` (from `Animal`), `serialize` (from `Serializable`), and `greet` (from `Greetable`), all type-checked. `new Fancy("Ada").greet()` is `hi Ada`, and `serialize()` turns the instance into `{"name":"Ada"}`.

```quiz
id: mx-constructor-type
question: "What does the helper type `type Constructor<T = {}> = new (...args: any[]) => T` describe?"
options:
  - text: "Any value callable with `new` and any arguments, producing a `T` — i.e. a class/constructor function"
    correct: true
  - "An instance of class `T`"
  - "A function that returns a `T` without `new`"
  - "The `constructor` property of an object"
explain: "`new (...args: any[]) => T` is a construct signature: it matches anything you can invoke with `new`. A mixin takes a `Constructor` as its base so it can `extend` it and return a new class."
```

## Requiring members from the base

The `Serializable` mixin worked on any base, but `Greetable` read `this.name` — it only makes sense on a base that *has* a `name`. The constraint `TBase extends Constructor<{ name: string }>` encodes exactly that requirement: the mixin accepts only bases whose instances have a `name: string`. Hand it a base without one and the compiler rejects the call before anything runs:

```console runnable
$ cat > mixin-bad.ts <<'EOF'
type Constructor<T = {}> = new (...args: any[]) => T

class Empty {}

function Greetable<TBase extends Constructor<{ name: string }>>(Base: TBase) {
  return class extends Base {
    greet() {
      return "hi " + this.name
    }
  }
}

const Bad = Greetable(Empty)
EOF

$ tsc --noEmit mixin-bad.ts
mixin-bad.ts(13,23): error TS2345: Argument of type 'typeof Empty' is not assignable to parameter of type 'Constructor<{ name: string; }>'.
  Property 'name' is missing in type 'Empty' but required in type '{ name: string; }'.
```

`TS2345` names the problem precisely: `Empty` has no `name`, but `Greetable`'s base must produce instances with `name: string`, so `Greetable(Empty)` is not allowed. The second line of the message spells out the missing property. This is the payoff of typing the pattern: a mixin that depends on base members says so in its signature, and misuse is a compile error at the call site, not a `this.name is undefined` crash later. The constraint syntax is the same `extends` from [[generic-constraints-and-defaults]], applied to a constructor type.

```quiz
id: mx-constraint
question: "A mixin reads `this.id` from its base. How do you make the compiler reject a base that lacks `id`?"
options:
  - text: "Constrain the base: `<TBase extends Constructor<{ id: string }>>`"
    correct: true
  - "Add a runtime `if (!this.id) throw` check"
  - "Cast `this` to `any` inside the mixin"
  - "Nothing can check it; mixins are untyped"
explain: "Constraining the generic base to `Constructor<{ id: string }>` tells TypeScript the mixin only accepts bases whose instances have `id`. Applying it to a base without `id` is `TS2345` at the call site — checked, not hoped."
```

```mistakes
- **Forgetting `...args: any[]` in the `Constructor` type.** A mixin's returned class calls `super(...args)` implicitly; the base constructor may take arguments, so the construct signature must accept them. `new () => T` would reject bases with constructor parameters.
- **Reading base members in an unconstrained mixin.** `<TBase extends Constructor>` knows nothing about the base's instances, so `this.name` is an error. Constrain to `Constructor<{ name: ... }>` when you need base members.
- **Expecting mixins to share state cleanly across the stack.** Each mixin adds its own members; two mixins that declare the same field name will collide. Keep mixed-in member names distinct.
- **Using a mixin where plain composition is clearer.** If you only need one capability and no stacking, a field holding a helper object is simpler than the generic-constructor machinery.
```

## Practice

```task
id: mx-loggable
title: Write and apply a mixin
goal: |
  Work in `~/lab/this-prototypes-and-mixins`. Write `loggable.ts` with the `Constructor` helper type, a base class `Service` whose constructor takes a `name: string` (store it with `public name` or `this.name`), and a mixin `Loggable` (unconstrained) that adds a method `log(msg: string)` returning `"LOG: " + msg`. Apply the mixin to `Service`, make an instance with name `"auth"`, and print the instance's `name`, then the result of `log("started")`.

  The output must be exactly:

  ```
  auth
  LOG: started
  ```
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - '`type Constructor<T = {}> = new (...args: any[]) => T`.'
  - 'A mixin is `function Loggable<TBase extends Constructor>(Base: TBase) { return class extends Base { log(msg: string) { ... } } }`.'
  - 'Apply it: `const LoggedService = Loggable(Service)`, then `new LoggedService("auth")`.'
checks:
  - name: The mixed-in class keeps the base name and adds log
    run: cd /home/learner/lab/this-prototypes-and-mixins && tsx loggable.ts
    expect: |
      auth
      LOG: started
solution: |
  cd ~/lab/this-prototypes-and-mixins
  cat > loggable.ts <<'EOF'
  type Constructor<T = {}> = new (...args: any[]) => T

  class Service {
    constructor(public name: string) {}
  }

  function Loggable<TBase extends Constructor>(Base: TBase) {
    return class extends Base {
      log(msg: string) {
        return "LOG: " + msg
      }
    }
  }

  const LoggedService = Loggable(Service)
  const s = new LoggedService("auth")
  console.log(s.name)
  console.log(s.log("started"))
  EOF
  tsx loggable.ts
```

```task
id: mx-constrained
title: Reject a base missing a required member
goal: |
  Still in `~/lab/this-prototypes-and-mixins`, write `needs-id.ts` with the `Constructor` helper, a mixin `Identified` constrained to `Constructor<{ id: string }>` that adds a method `short()` returning `this.id.slice(0, 4)`, and a class `NoId {}` with no `id`. Apply the mixin to `NoId` so the compiler rejects it.

  Confirm the compiler catches it: `tsc --noEmit needs-id.ts` must report a `TS2345` error.
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - 'Constrain the base: `function Identified<TBase extends Constructor<{ id: string }>>(Base: TBase)`.'
  - 'Apply it to a base with no `id`: `const Bad = Identified(NoId)`.'
  - 'Grep the compiler output for `TS2345`.'
checks:
  - name: Applying the mixin to a base without id is a TS2345 error
    run: cd /home/learner/lab/this-prototypes-and-mixins && tsc --noEmit needs-id.ts 2>&1 | grep -q 'TS2345' && echo caught
    expect: caught
solution: |
  cd ~/lab/this-prototypes-and-mixins
  cat > needs-id.ts <<'EOF'
  type Constructor<T = {}> = new (...args: any[]) => T

  class NoId {}

  function Identified<TBase extends Constructor<{ id: string }>>(Base: TBase) {
    return class extends Base {
      short() {
        return this.id.slice(0, 4)
      }
    }
  }

  const Bad = Identified(NoId)
  EOF
  tsc --noEmit needs-id.ts 2>&1 | grep 'TS2345'
```
