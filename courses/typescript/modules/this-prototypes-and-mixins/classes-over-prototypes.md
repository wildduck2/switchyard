---
id: classes-over-prototypes
title: "Classes over prototypes"
summary: "A `class` is not a new kind of thing in JavaScript. It is syntax over the prototype chain from the-prototype-chain lesson. The methods of a class live on one shared `Class.prototype` object, and the hidden prototype link of every instance points at it. `instanceof` is a walk up that chain, and `static` members live on the constructor itself. This lesson proves each of those by inspecting a real class at runtime. Methods are not own properties of the instance, `getPrototypeOf(instance)` is `Class.prototype`, and a static member can be reached through the class but not through the object."
minutes: 25
objectives:
  - "Explain a class as syntax over the prototype chain"
  - "Show that methods live on `Class.prototype`, shared by all instances"
  - "Confirm `getPrototypeOf(instance) === Class.prototype`"
  - "Read `instanceof` as a walk up the prototype chain"
  - "Find `static` members on the constructor, not on instances"
sources:
  - title: "MDN: Classes"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes
  - title: "TypeScript Handbook: Classes"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html
  - title: "MDN: instanceof"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/instanceof
resources:
  - title: "MDN: Object.getPrototypeOf"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/getPrototypeOf
    kind: reference
    note: "The function this lesson uses to show that the hidden prototype link of an instance points at `Class.prototype`. It connects the class syntax to the chain from the-prototype-chain lesson."
  - title: "MDN: static"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/static
    kind: reference
    note: "The page explains that static properties are accessed on the class itself and cannot be accessed directly on its instances, which is why `species` reads as `undefined` through `rex` in this lesson."
---

## A class is prototype syntax

The-prototype-chain lesson built a chain by hand with `Object.create`. A `class` does the same thing with nicer syntax. The methods you write in the class body are put on a single shared object, `Class.prototype`, and every instance is linked to it. Nothing about the chain changed, only how you write it. You can check the whole model by inspecting a class at runtime:

```console runnable
$ cd ~/lab/this-prototypes-and-mixins

$ cat > desugar.ts <<'EOF'
class Dog {
  constructor(public name: string) {}
  speak() {
    return this.name + " barks"
  }
  static species = "Canis familiaris"
}

const rex = new Dog("Rex")

// the method is not on the instance; it is on Dog.prototype
console.log(rex.hasOwnProperty("name"))
console.log(rex.hasOwnProperty("speak"))
console.log(Object.getPrototypeOf(rex) === Dog.prototype)
console.log(Dog.prototype.speak.call(rex))

// instanceof walks the prototype chain
console.log(rex instanceof Dog)

// static lives on the constructor, not the instance
console.log(Dog.species)
console.log((rex as any).species)
EOF

$ tsx desugar.ts
true
false
true
Rex barks
true
Canis familiaris
undefined
```

Every line confirms a piece of the model. `rex.hasOwnProperty("name")` is `true`, because the constructor assigned `name` to the instance, so it is an own property. But `rex.hasOwnProperty("speak")` is `false`. `speak` is not on the instance. It lives on `Dog.prototype`, shared by every `Dog`. `getPrototypeOf(rex) === Dog.prototype` is `true`, because the hidden link of the instance points straight at that shared object, like the link from `dog` to `animal` in the-prototype-chain lesson. `Dog.prototype.speak.call(rex)` reaches the method directly and runs it with `this` as `rex`, so it prints `Rex barks`. `rex instanceof Dog` is `true`, because `Dog.prototype` is on the chain of `rex`. Last, `species` is a `static`, so `Dog.species` prints `Canis familiaris`, and reading it through the instance prints `undefined`. The cast in `(rex as any).species` is there because `tsc` rejects `rex.species` with `TS2576`, which asks whether you meant `Dog.species`.

```quiz
id: cop-methods-shared
question: "You create 1,000 instances of a class with a `render()` method. How many copies of the `render` function exist?"
options:
  - text: "One, because `render` lives on `Class.prototype`, shared by every instance"
    correct: true
  - "1,000, because each instance gets its own copy"
  - "1,001, because there is one for each instance plus one on the class"
  - "None, because the function is created only when `render` is first called"
explain: "An ordinary method is defined once on the prototype of the class. All instances share it through their prototype link, so there is a single function. A field arrow function is the exception, because it is built for each instance, which is the memory cost from the arrow-functions-and-this lesson."
```

## `instanceof` walks the chain

`rex instanceof Dog` returned `true` above, and it is not a special type check. It is the prototype chain again. `x instanceof C` asks whether `C.prototype` is anywhere on the prototype chain of `x`. With inheritance, that makes an instance of a subclass an instance of its base class too, because the prototype of the base class is further up the same chain:

```console runnable
$ cat > inst.ts <<'EOF'
class Animal {}
class Dog extends Animal {}

const rex = new Dog()

console.log(rex instanceof Dog)
console.log(rex instanceof Animal)
console.log(Object.getPrototypeOf(Dog.prototype) === Animal.prototype)
EOF

$ tsx inst.ts
true
true
true
```

`rex instanceof Dog` is `true`, one step up the chain. `rex instanceof Animal` is `true` as well, because `extends` sets the prototype of `Dog.prototype` to `Animal.prototype`, and the third line checks that link directly. So the chain of `rex` goes from `rex` to `Dog.prototype`, then to `Animal.prototype` and `Object.prototype`, and ends at `null`. `instanceof` finds both `Dog.prototype` and `Animal.prototype` on it. `extends` links prototypes, and `instanceof` searches them. The class syntax that [[classes]] covers is a readable layer over the mechanism from the-prototype-chain lesson.

```quiz
id: cop-instanceof
question: "`class Dog extends Animal {}`, and `rex = new Dog()`. Why is `rex instanceof Animal` true?"
options:
  - text: "`Animal.prototype` is on the prototype chain of `rex`, because `extends` links `Dog.prototype` up to it"
    correct: true
  - "The names match, because `instanceof` compares the text of the class names"
  - "Every object passes, because every object is an instance of every class"
  - "`rex` came from `Animal`, because `new Dog()` calls only the `Animal` constructor"
explain: "`instanceof` walks the prototype chain looking for the `.prototype` of the class on its right. `extends` puts `Animal.prototype` above `Dog.prototype` on the chain, so both are found and both `instanceof` checks are true."
```

```mistakes
- **Believing each instance owns its methods.** Ordinary methods live once on `Class.prototype`, so `instance.hasOwnProperty("method")` is `false`. Fields are own properties, including field arrow functions and the fields that the constructor sets.
- **Reading a `static` through an instance.** A static member is on the constructor, so you read `Class.thing`, not `instance.thing`. Through an instance it is `undefined`, and `tsc` reports `TS2576`.
- **Treating `instanceof` as a name check.** It searches the prototype chain for one specific `prototype` object. Two different classes with the same name do not match each other. An array created in another realm, such as an iframe with its own set of global objects, fails `instanceof Array`, because its prototype is the `Array.prototype` of that realm.
- **Expecting the emitted JavaScript to rewrite classes as `Foo.prototype.bar = ...`.** Modern targets keep real `class` syntax in the output, and TypeScript 7 removed the ES5 target, so `--target es5` is error `TS5108`. The prototype model is what `class` means at runtime, not a rewrite that you will see in the emitted code.
```

## Practice

```task
id: cop-shared-method
title: Prove a method is shared, not owned
goal: |
  Work in `~/lab/this-prototypes-and-mixins`. Write `shared.ts` with three parts:

  - A class `Widget` whose constructor sets `this.id` from a `number` argument, with a method `render()`.
  - Two instances, `a` and `b`.
  - Three `console.log` calls. They print `a.hasOwnProperty("id")`, then `a.hasOwnProperty("render")`, then `Object.getPrototypeOf(a) === Object.getPrototypeOf(b)`, which shows whether both instances share one prototype.

  The output of `tsx shared.ts` must be exactly:

  ```
  true
  false
  true
  ```
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - 'Set `this.id` in the constructor so that it is an own property, and define `render()` as a normal method so that it lives on the prototype.'
  - '`a.hasOwnProperty("render")` is `false` because the method is shared on `Widget.prototype`.'
  - 'Both instances link to the same `Widget.prototype`, so the prototypes are `===`.'
checks:
  - name: The field is owned and the method and prototype are shared
    run: cd /home/learner/lab/this-prototypes-and-mixins && tsx shared.ts
    expect: |
      true
      false
      true
solution: |
  cd ~/lab/this-prototypes-and-mixins
  cat > shared.ts <<'EOF'
  class Widget {
    id: number
    constructor(id: number) {
      this.id = id
    }
    render() {
      return "widget " + this.id
    }
  }

  const a = new Widget(1)
  const b = new Widget(2)

  console.log(a.hasOwnProperty("id"))
  console.log(a.hasOwnProperty("render"))
  console.log(Object.getPrototypeOf(a) === Object.getPrototypeOf(b))
  EOF
  tsx shared.ts
```

```task
id: cop-static-vs-instance
title: Static on the class, not the instance
goal: |
  Work in `~/lab/this-prototypes-and-mixins`. Write `counter.ts` with three parts:

  - A class `Account` with a `static count = 0` and an `owner` string. Its constructor stores the owner and increments `Account.count`.
  - Two accounts, `a` and `b`.
  - Two `console.log` calls. The first prints `Account.count`, the static that all instances share, and the second prints `a instanceof Account`.

  The output of `tsx counter.ts` must be exactly:

  ```
  2
  true
  ```
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - 'A `static count = 0` lives on `Account`, so increment it with `Account.count++` in the constructor.'
  - 'Two `new Account(...)` calls run the constructor twice, so `Account.count` is `2`.'
  - '`acc instanceof Account` is `true`.'
checks:
  - name: The static counts all instances and instanceof holds
    run: cd /home/learner/lab/this-prototypes-and-mixins && tsx counter.ts
    expect: |
      2
      true
solution: |
  cd ~/lab/this-prototypes-and-mixins
  cat > counter.ts <<'EOF'
  class Account {
    static count = 0
    owner: string
    constructor(owner: string) {
      this.owner = owner
      Account.count++
    }
  }

  const a = new Account("Ada")
  const b = new Account("Grace")

  console.log(Account.count)
  console.log(a instanceof Account)
  EOF
  tsx counter.ts
```
