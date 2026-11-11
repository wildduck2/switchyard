---
id: class-decorators
title: "Class decorators"
summary: "A class decorator receives the class constructor as its `value` and a `ClassDecoratorContext` as its context, and what it returns decides the class's fate: return the class (or nothing) to leave it alone, or return a different constructor to replace it. Returning a subclass is the standard way to graft on members — a decorator can wrap every instance with an extra field or method without the class's own code knowing. This lesson writes an observational decorator that only watches, a replacing decorator that returns `class extends value { ... }` to add a field and a `toJSON`, the generic constructor bound (`T extends new (...args: any[]) => any`) that types both correctly, and the `addInitializer` hook that runs once after the class is set up with `this` bound to the class itself."
minutes: 26
objectives:
  - "Receive the class as `value` and read `ClassDecoratorContext`"
  - "Write an observational decorator that returns the class unchanged"
  - "Replace a class by returning `class extends value { ... }`"
  - "Type a class decorator with the generic constructor bound"
  - "Run class-level setup once with `context.addInitializer`"
sources:
  - title: "TypeScript 5.0 release notes: Decorators"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-0.html#decorators
  - title: "TC39 decorators: Class decorators"
    url: https://github.com/tc39/proposal-decorators#class-decorators
resources:
  - title: "TypeScript Handbook: Class Decorators"
    url: https://www.typescriptlang.org/docs/handbook/decorators.html#class-decorators
    kind: docs
    note: "The handbook section on class decorators. It describes the legacy model's return rules, which still match the standard model's at the class level: return a constructor to replace, return nothing to keep."
  - title: "MDN: extends"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/extends
    kind: reference
    note: "A replacing class decorator returns `class extends value`, so the subclass mechanics MDN describes — constructor chaining, member inheritance — are exactly what the decorator relies on."
---

## The class is the value

A class decorator's first parameter is the class itself — the constructor function. Its second is a `ClassDecoratorContext`, whose most useful field is `name`. The simplest class decorator looks at the class and hands it back:

```console runnable
$ mkdir -p ~/lab/decorators-and-metadata/class-decorators

$ cd ~/lab/decorators-and-metadata/class-decorators

$ cat > seal.ts <<'EOF'
function sealed(value: Function, context: ClassDecoratorContext) {
  Object.seal(value)
  Object.seal(value.prototype)
  console.log("sealed " + String(context.name))
}

@sealed
class Greeter {
  greeting = "hi"
}

new Greeter()
EOF

$ tsx seal.ts
sealed Greeter
```

`sealed` takes the class as `value` and seals it, so no new static or prototype members can be added later. It returns nothing, so `Greeter` stays `Greeter`. This is the **observational** pattern: reach into the class, do something with it, and leave the class binding itself alone. Returning `undefined` from a class decorator means "keep the class as it is."

Here `value` is typed `Function`, which is enough to call `Object.seal` on it. When you want to *construct* the class or extend it, you need a more precise type — the generic constructor bound, below.

## What a class decorator returns decides the class's fate

A class decorator has one lever the others share in spirit but it uses most directly: its return value **replaces the class**. Return nothing and the class is untouched. Return a constructor and the name `Greeter` now points at *that* constructor instead. The standard way to add behaviour is to return a subclass:

```console runnable
$ cd ~/lab/decorators-and-metadata/class-decorators

$ cat > note.ts <<'EOF'
function serialized<T extends new (...args: any[]) => any>(value: T, context: ClassDecoratorContext) {
  return class extends value {
    savedAt = "2020-01-01"
    toJSON() {
      return { ...this }
    }
  }
}

@serialized
class Note {
  constructor(public text: string) {}
}

const n = new Note("hello") as Note & { savedAt: string; toJSON(): object }
console.log(n.text)
console.log(n.savedAt)
console.log(JSON.stringify(n))
EOF

$ tsx note.ts
hello
2020-01-01
{"text":"hello","savedAt":"2020-01-01"}
```

Read the three lines. `n.text` is `hello`, from the original `Note`. `n.savedAt` is `2020-01-01`, a field the decorator's subclass added — the `Note` source never mentions `savedAt`. And `JSON.stringify(n)` runs the `toJSON` the subclass supplied and includes both fields. The decorator grafted a field and a method onto every `Note`, and the class's own code is none the wiser.

The `as Note & { savedAt: string; toJSON(): object }` cast is there because the compiler types `new Note(...)` as the *original* `Note`; the extra members the decorator adds are not visible in `Note`'s declared type. Declaring the richer shape at the construction site is the honest way to reach the added members. Getting a decorator's return type to flow into the class type automatically is possible but fiddly, and most code uses a cast here.

## The generic constructor bound

`serialized` types its parameter as `T extends new (...args: any[]) => any`. Read that bound piece by piece: `new (...args: any[]) => any` is "anything you can call with `new` and any arguments" — a constructor. `T extends` that makes `T` a type variable pinned to the *specific* class passed in, so `class extends value` is legal (you can only extend a constructor) and the return type stays related to `T`.

If you typed `value` as plain `Function`, `class extends value` would be rejected — the compiler does not know `Function` is constructable. The generic bound is the price of returning a subclass, and it is the standard shape for any class decorator that extends or reconstructs its class.

```quiz
id: cd-return-replaces
question: "A class decorator returns `class extends value { tag = 1 }`. What happens to the decorated class?"
options:
  - text: "The class binding now points at the returned subclass, so every instance has the extra `tag` field"
    correct: true
  - "Nothing — a class decorator's return value is ignored"
  - "The original class and the subclass both exist under different names"
  - "It is a compile error to return anything from a class decorator"
explain: "A class decorator's return value replaces the class. Returning a subclass is the standard way to add members: the decorated name resolves to the subclass, so all instances gain what the subclass declares."
```

## Running setup once with addInitializer

The context has an `addInitializer(fn)` method. For a class decorator, the function you register runs **once**, right after the class is fully set up, with `this` bound to the class itself:

```console runnable
$ cd ~/lab/decorators-and-metadata/class-decorators

$ cat > register.ts <<'EOF'
const registry: string[] = []

function register(value: unknown, context: ClassDecoratorContext) {
  context.addInitializer(function (this: unknown) {
    registry.push(String(context.name))
  })
}

@register
class Alpha {}
@register
class Beta {}

console.log(registry)
EOF

$ tsx register.ts
[ 'Alpha', 'Beta' ]
```

By the time the first `console.log` runs, both initializers have already fired — the array holds `[ 'Alpha', 'Beta' ]`. For a class decorator the initializer is class-level, not per-instance; it is a place to run registration or side-effecting setup after decoration completes. (Method and field decorators also have `addInitializer`, but there it runs *per instance* — a difference the next lessons use.)

```quiz
id: cd-value-type
question: "Why does a class decorator that returns `class extends value { ... }` type its parameter as `T extends new (...args: any[]) => any` rather than `Function`?"
options:
  - text: "`Function` is not known to be constructable, so `class extends value` is rejected; the constructor bound tells the compiler `value` is a class"
    correct: true
  - "`Function` is deprecated in TypeScript 5"
  - "The bound makes the decorator run faster"
  - "`Function` can only be used for method decorators"
explain: "You can only `extend` something the compiler knows is a constructor. The generic bound `new (...args: any[]) => any` pins `value` to the actual class passed in, making `class extends value` legal and keeping the return type related to the input."
```

```mistakes
- **Returning a value you did not mean to replace with.** A class decorator's return value *replaces the class*. Return nothing when you only want to observe; return a constructor only when you mean to swap the class.
- **Typing `value` as `Function` then trying to extend it.** `class extends value` needs the generic constructor bound. `Function` is not constructable as far as the checker is concerned.
- **Expecting the added members on the original type.** The compiler types `new Note(...)` as the declared `Note`; members a decorator's subclass adds are not in that type. Cast at the construction site, or model the added shape explicitly.
- **Assuming a class decorator's `addInitializer` runs per instance.** At the class level it runs once, after decoration, with `this` as the class. Per-instance initializers come from method and field decorators.
```

## Practice

```task
id: cd-branded
title: Replace a class to stamp a brand on it
goal: |
  Work in `~/lab/decorators-and-metadata/class-decorators`. Write
  `product.ts` with a class decorator `branded` that returns a subclass
  adding a `brand` field set to the string `acme` and a
  `label(): string` method returning `brand + ": " + this.name`. Apply it to
  a class `Product` whose constructor takes `public name: string`.

  Construct a `new Product("widget")` (cast it to reach the added members),
  and print the `brand` field and then `label()`.

  Running it with `tsx` must print exactly:

  ```
  acme
  acme: widget
  ```
setup: |
  mkdir -p /home/learner/lab/decorators-and-metadata/class-decorators
hints:
  - 'Type the decorator `function branded<T extends new (...args: any[]) => any>(value: T, context: ClassDecoratorContext)` and `return class extends value { ... }`.'
  - 'Inside the subclass, `this.name` is available because the base `Product` declares it via `public name`.'
  - 'At the construction site, cast: `new Product("widget") as Product & { brand: string; label(): string }`.'
checks:
  - name: The file type-checks
    run: cd /home/learner/lab/decorators-and-metadata/class-decorators && tsc --noEmit product.ts && echo ok
    expect: ok
  - name: The decorator returns an extending subclass
    run: cd /home/learner/lab/decorators-and-metadata/class-decorators && grep -qE 'class extends value' product.ts && echo ok
    expect: ok
  - name: Running it prints the brand then the label
    run: cd /home/learner/lab/decorators-and-metadata/class-decorators && tsx product.ts
    expect: |
      acme
      acme: widget
solution: |
  cd ~/lab/decorators-and-metadata/class-decorators
  cat > product.ts <<'EOF'
  function branded<T extends new (...args: any[]) => any>(value: T, context: ClassDecoratorContext) {
    return class extends value {
      brand = "acme"
      label(): string {
        return this.brand + ": " + (this as unknown as { name: string }).name
      }
    }
  }

  @branded
  class Product {
    constructor(public name: string) {}
  }

  const p = new Product("widget") as Product & { brand: string; label(): string }
  console.log(p.brand)
  console.log(p.label())
  EOF
  tsx product.ts
```
