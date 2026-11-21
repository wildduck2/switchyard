---
id: class-decorators
title: "Class decorators"
summary: "A class decorator receives the class constructor as its `value` and a `ClassDecoratorContext` as its context, and what it returns decides what happens to the class. Return the class, or nothing, to leave it alone, or return a different constructor to replace it. Returning a subclass is the standard way to add members, so a decorator can give every instance an extra field or method without any change to the code of the class. This lesson writes a decorator that only observes and a replacing decorator that returns `class extends value { ... }` to add a field and a `toJSON`. It explains the generic constructor bound `T extends new (...args: any[]) => any` that types the replacing decorator, and the `addInitializer` hook that runs once after the class is set up, with `this` bound to the class itself."
minutes: 26
objectives:
  - "Receive the class as `value` and read `ClassDecoratorContext`"
  - "Write a decorator that only observes and returns nothing"
  - "Replace a class by returning `class extends value { ... }`"
  - "Type a class decorator with the generic constructor bound"
  - "Run class-level setup once with `context.addInitializer`"
sources:
  - title: "TypeScript 5.0 release notes: Decorators"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-0.html#decorators
  - title: "TC39: Decorators proposal, class decorators"
    url: https://github.com/tc39/proposal-decorators#class-decorators
resources:
  - title: "TypeScript Handbook: Class Decorators"
    url: https://www.typescriptlang.org/docs/handbook/decorators.html#class-decorators
    kind: docs
    note: "The handbook section on class decorators. It describes the return rules of the legacy model, which match the standard model at the class level. Return a constructor to replace the class, and return nothing to keep it."
  - title: "MDN: extends"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/extends
    kind: reference
    note: "A replacing class decorator returns `class extends value`, so it relies on the subclass behavior that MDN describes, such as the constructor chain and inherited members."
---

## The class is the value

The first parameter of a class decorator is the class itself, which is the constructor function. The second is a `ClassDecoratorContext`, whose most useful field is `name`. The simplest class decorator works on the class and leaves it in place:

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

`sealed` takes the class as `value` and seals it, so no new static or prototype members can be added later. It prints `sealed Greeter` and returns nothing, so `Greeter` stays `Greeter`. This is the observing pattern. You reach into the class, do something with it and leave the name `Greeter` bound to the same class. Returning `undefined` from a class decorator means that the class stays as it is.

Here `value` is typed `Function`, which is enough to call `Object.seal` on it. When you want to construct the class or extend it, you need a more precise type, the generic constructor bound that comes below.

## The return value replaces the class

The return value of a class decorator replaces the class. Return nothing, and the class is untouched. Return a constructor, and the name of the class now points at that constructor instead. The standard way to add behavior is to return a subclass:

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

Read the three lines. `n.text` is `hello`, from the original `Note`. `n.savedAt` is `2020-01-01`, a field that the subclass of the decorator added, although the `Note` source never mentions `savedAt`. `JSON.stringify(n)` runs the `toJSON` that the subclass supplied and includes both fields. The decorator added a field and a method to every `Note`, and the code of the class did not change.

The `as Note & { savedAt: string; toJSON(): object }` cast is there because the compiler types `new Note(...)` as the original `Note`. The extra members that the decorator adds are not in the declared type of `Note`, and without the cast, `n.savedAt` fails with `TS2339: Property 'savedAt' does not exist on type 'Note'.` TypeScript does not let a decorator change the type of the class that it decorates. So declaring the larger shape where you construct the object is the honest way to reach the added members, and most code uses a cast here.

## The generic constructor bound

`serialized` types its parameter as `T extends new (...args: any[]) => any`. Read that bound piece by piece. `new (...args: any[]) => any` means anything that you can call with `new` and any arguments, which is a constructor. `T extends` that makes `T` a type variable tied to the specific class passed in. So `class extends value` is legal, because you can only extend a constructor, and the return type stays related to `T`.

If you typed `value` as plain `Function`, `class extends value` would fail with `TS2507: Type 'Function' is not a constructor function type.`, because the compiler does not know that a `Function` can be called with `new`. The generic bound is the cost of returning a subclass, and it is the standard shape for any class decorator that extends or rebuilds its class.

```quiz
id: cd-return-replaces
question: "A class decorator returns `class extends value { tag = 1 }`. What happens to the decorated class?"
options:
  - text: "Every instance has the extra `tag` field, because the name of the class now points at the returned subclass"
    correct: true
  - "Nothing, because the return value of a class decorator is ignored"
  - "Both classes exist under different names, because the subclass gets a new name"
  - "It is a compile error, because a class decorator cannot return anything"
explain: "The return value of a class decorator replaces the class. Returning a subclass is the standard way to add members. The decorated name refers to the subclass, so all instances get what the subclass declares."
```

## Running setup once with addInitializer

The context has an `addInitializer(fn)` method. For a class decorator, the function that you register runs once, right after the class is fully set up, with `this` bound to the class itself:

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

By the time `console.log` runs, both initializers have already run, and the array holds `[ 'Alpha', 'Beta' ]`. For a class decorator, the initializer runs once for the class, not once for each instance. It is a place for registration or other setup with side effects after decoration completes. Method and field decorators also have `addInitializer`, but for instance members it runs once for each instance, a difference that the next lessons use.

```quiz
id: cd-value-type
question: "Why does a class decorator that returns `class extends value { ... }` type its parameter as `T extends new (...args: any[]) => any` rather than `Function`?"
options:
  - text: "The bound tells the compiler that `value` is a class, because `class extends value` fails with `TS2507` on a `Function`"
    correct: true
  - "`Function` is deprecated, because TypeScript 5 removed it"
  - "The bound makes the decorator faster, because typed code runs faster"
  - "`Function` is only for method decorators, because methods are functions"
explain: "You can only extend something that the compiler knows is a constructor. The generic bound `new (...args: any[]) => any` ties `value` to the actual class passed in, which makes `class extends value` legal and keeps the return type related to the input."
```

```mistakes
- **Returning a value by accident.** The return value of a class decorator replaces the class. Return nothing when you only want to observe, and return a constructor only when you mean to swap the class.
- **Typing `value` as `Function` and then extending it.** `class extends value` needs the generic constructor bound. Otherwise it fails with `TS2507`, because the checker does not know that a `Function` can be called with `new`.
- **Expecting the added members on the original type.** The compiler types `new Note(...)` as the declared `Note`, and the members that the subclass adds are not in that type, which is `TS2339`. Cast where you construct the object, or write the added shape out.
- **Assuming that the `addInitializer` of a class decorator runs for each instance.** At the class level, it runs once after decoration, with `this` as the class. Initializers for each instance come from method and field decorators.
```

## Practice

```task
id: cd-branded
title: Replace a class to stamp a brand on it
goal: |
  Work in `~/lab/decorators-and-metadata/class-decorators`. Write
  `product.ts` with a class decorator `branded` that returns a subclass.
  The subclass adds a `brand` field set to the string `acme` and a
  `label(): string` method that returns `brand + ": " + this.name`. Apply
  the decorator to a class `Product` whose constructor takes
  `public name: string`.

  Construct a `new Product("widget")`, and cast it so that you can reach the
  added members. Print the `brand` field and then `label()`.

  One check runs `tsc --noEmit product.ts`, which must report no errors.
  Another looks for `class extends value` in `product.ts`. The output of
  `tsx product.ts` must be exactly:

  ```
  acme
  acme: widget
  ```
setup: |
  mkdir -p /home/learner/lab/decorators-and-metadata/class-decorators
hints:
  - 'Type the decorator `function branded<T extends new (...args: any[]) => any>(value: T, context: ClassDecoratorContext)` and `return class extends value { ... }`.'
  - 'Inside the subclass, `this.name` type-checks, because the bound `new (...args: any[]) => any` makes the instance type of the base `any`.'
  - 'Where you construct the object, cast it, as in `new Product("widget") as Product & { brand: string; label(): string }`.'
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
