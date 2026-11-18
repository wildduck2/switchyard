---
id: mixins
title: "Mixins"
summary: "A mixin is a function that takes a base class and returns a new class that extends it with extra members. It lets you combine behavior from several sources, while single inheritance lets a class extend only one parent. TypeScript types the pattern with a `Constructor` helper type, `new (...args: any[]) => T`, and a generic base parameter, so the returned class carries every mixed-in member with full type checking. This lesson builds the `Constructor` helper, writes two mixins and stacks them onto a base class. Then it uses a constrained `Constructor<{...}>` to require that the base already has the members a mixin depends on."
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
  - title: "MDN: extends (Mix-ins)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/extends#mix-ins
  - title: "TypeScript Handbook: Generic Constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
resources:
  - title: "TypeScript Handbook: Classes (Class Expressions)"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#class-expressions
    kind: docs
    note: "A mixin returns an anonymous `class extends Base {}`, which is a class expression. This section covers the syntax for a class without a name, which every mixin in this lesson uses."
  - title: "MDN: new"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/new
    kind: reference
    note: "The reference for the `new` operator, which creates an instance from a constructor. The `Constructor` helper type in this lesson describes any value that you can call with `new`."
---

## Why mixins

A class can `extend` only one parent. When a type needs behavior from several independent sources, such as being serializable and being able to greet, single inheritance forces you to pick one and copy the rest. A *mixin* avoids that. It is a function that takes a base class and returns a subclass with extra members added. Because the base is a parameter, you can pass the output of one mixin into the next and stack them. The pattern rests on one helper type that describes a value you can call with `new`:

```console runnable
$ cd ~/lab/this-prototypes-and-mixins

$ cat > mixin.ts <<'EOF'
type Constructor<T = {}> = new (...args: any[]) => T

class Animal {
  constructor(public name: string) {}
}

// a mixin that adds independent behavior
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

`Constructor<T>` is the key type. `new (...args: any[]) => T` means anything that you can call with `new` and any arguments, and that produces a `T`. Each mixin is generic over `TBase extends Constructor`, takes a `Base` class and returns `class extends Base { … }`. That is an anonymous class expression, which keeps everything the base had and adds its own method. `Serializable` adds `serialize`, and `Greetable` adds `greet`. `Greetable(Serializable(Animal))` stacks them, so the result `Fancy` is a class with `name` from `Animal`, `serialize` from `Serializable` and `greet` from `Greetable`, all type-checked. `new Fancy("Ada")` makes `a`, so `a.greet()` prints `hi Ada`. `a.serialize()` prints `{"name":"Ada"}`, because `JSON.stringify` includes only the own properties of the instance, and the methods live on the prototypes.

```quiz
id: mx-constructor-type
question: "What does the helper type `type Constructor<T = {}> = new (...args: any[]) => T` describe?"
options:
  - text: "A class or constructor function, because `new (...args: any[]) => T` matches any value you can call with `new` to produce a `T`"
    correct: true
  - "An instance of class `T`, because `T` is the type the signature returns"
  - "A function that returns a `T` without `new`, because the arrow describes a plain call"
  - "The `constructor` property of an object, because the type is named `Constructor`"
explain: "`new (...args: any[]) => T` is a construct signature, which matches anything that you can call with `new`. A mixin takes a `Constructor` as its base so that it can `extend` it and return a new class."
```

## Requiring members from the base

The `Serializable` mixin worked on any base, but `Greetable` read `this.name`, so it makes sense only on a base that has a `name`. The constraint `TBase extends Constructor<{ name: string }>` states that requirement. The mixin accepts only bases whose instances have a `name: string`. Pass it a base without one, and the compiler rejects the call before anything runs:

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

The position `(13,23)` points at `Empty` in `Greetable(Empty)`. `Empty` has no `name`, but the base of `Greetable` must produce instances with `name: string`, so the call is not allowed. The second line of the message names the missing property. This is what typing the pattern gives you. A mixin that depends on base members says so in its signature, and a wrong base is a compile error at the call site, instead of a `greet()` that returns `hi undefined` at runtime. The constraint syntax is the same `extends` that [[generic-constraints-and-defaults]] covers, applied to a constructor type.

```quiz
id: mx-constraint
question: "A mixin reads `this.id` from its base. How do you make the compiler reject a base that lacks `id`?"
options:
  - text: "Constrain the base with `<TBase extends Constructor<{ id: string }>>`, because the compiler then checks every base passed in"
    correct: true
  - "Add an `if (!this.id) throw` check, because the compiler reads runtime checks"
  - "Cast `this` to `any` inside the mixin, because the cast makes the compiler check `id`"
  - "Nothing, because the compiler cannot check the base of a mixin"
explain: "Constraining the generic base to `Constructor<{ id: string }>` tells TypeScript that the mixin accepts only bases whose instances have `id`. Applying it to a base without `id` is `TS2345` at the call site, before the program runs."
```

```mistakes
- **Forgetting `...args: any[]` in the `Constructor` type.** The class that a mixin returns passes its arguments on to the base constructor, which may take some, so the construct signature must accept them. With `new () => T`, the mixin class is `TS2545`, which asks for a single rest parameter of type `any[]`, and passing a base with constructor parameters is `TS2345`.
- **Reading base members in an unconstrained mixin.** `<TBase extends Constructor>` knows nothing about the instances of the base, so `this.name` is `TS2339`. Constrain the base to `Constructor<{ name: string }>` when you need its members.
- **Declaring the same member in two mixins.** They do not merge. The mixin applied last wins at runtime, because its class extends the other. If the two declare a field with different types, such as `tag = 1` and `tag = "x"`, `tsc` reports nothing, and the type of `tag` becomes `never` while the value is `"x"`. Keep mixed-in member names distinct.
- **Using a mixin where plain composition is clearer.** If you need only one capability and no stacking, a field that holds a helper object is simpler than a generic constructor.
```

## Practice

```task
id: mx-loggable
title: Write and apply a mixin
goal: |
  Work in `~/lab/this-prototypes-and-mixins`. Write `loggable.ts` with four parts:

  - The `Constructor` helper type.
  - A base class `Service` whose constructor takes a `name: string` and stores it, with `public name` or with `this.name`.
  - An unconstrained mixin `Loggable` that adds a method `log(msg: string)` that returns `"LOG: " + msg`.
  - The mixin applied to `Service`, an instance with the name `"auth"`, and two `console.log` calls that print the `name` of the instance and the result of `log("started")`.

  The output of `tsx loggable.ts` must be exactly:

  ```
  auth
  LOG: started
  ```
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - 'The helper type is `type Constructor<T = {}> = new (...args: any[]) => T`.'
  - 'The mixin is `function Loggable<TBase extends Constructor>(Base: TBase) { return class extends Base { log(msg: string) { ... } } }`.'
  - 'Apply it with `const LoggedService = Loggable(Service)`, then call `new LoggedService("auth")`.'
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
  Work in `~/lab/this-prototypes-and-mixins`. Write `needs-id.ts` with four parts:

  - The `Constructor` helper type.
  - A mixin `Identified`, constrained to `Constructor<{ id: string }>`, that adds a method `short()` that returns `this.id.slice(0, 4)`.
  - A class `NoId {}` with no `id`.
  - A call that applies the mixin to `NoId`, which the compiler rejects.

  The check runs `tsc --noEmit needs-id.ts`, and its output must contain `TS2345`.
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - 'Constrain the base with `function Identified<TBase extends Constructor<{ id: string }>>(Base: TBase)`.'
  - 'Apply it to a base with no `id`, as in `const Bad = Identified(NoId)`.'
  - 'The check searches the `tsc` output for `TS2345`.'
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
