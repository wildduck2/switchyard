---
id: classes-over-prototypes
title: "Classes over prototypes"
summary: "A `class` is not a new kind of thing in JavaScript — it is syntax over the prototype chain from the last lesson. A class's methods live on one shared `Class.prototype` object, every instance's hidden prototype link points at it, `instanceof` is a walk up that chain, and `static` members live on the constructor itself. This lesson proves each of those by inspecting a real class at runtime: methods are not own properties of the instance, `getPrototypeOf(instance)` is `Class.prototype`, and a static is reachable on the class but not the object."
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
    note: "The function used here to prove an instance's hidden prototype link points at `Class.prototype` — the bridge between the class syntax and the chain from the previous lesson."
  - title: "MDN: static"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/static
    kind: reference
    note: "Why a `static` member lives on the constructor function rather than on instances, and how that maps onto the prototype model this lesson inspects."
---

## A class is prototype syntax

The last lesson built a prototype chain by hand with `Object.create`. A `class` does the same thing with nicer syntax: the methods you write in the class body are put on a single shared object, `Class.prototype`, and every instance is linked to it. Nothing about the chain changed — only how you spell it. You can prove the whole model by inspecting a class at runtime:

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

Every line confirms a piece of the model. `rex.hasOwnProperty("name")` is `true` — `name` was assigned to the instance by the constructor, so it is an own property. But `rex.hasOwnProperty("speak")` is `false` — `speak` is *not* on the instance; it lives on `Dog.prototype`, shared by every `Dog` ever made. `getPrototypeOf(rex) === Dog.prototype` is `true`: the instance's hidden link points straight at that shared object, exactly like `dog`→`animal` in the last lesson. `Dog.prototype.speak.call(rex)` reaches the method directly and runs it with `this` as `rex`, printing `Rex barks`. `rex instanceof Dog` is `true` because `Dog.prototype` is found on `rex`'s chain. And `species`, a `static`, is on the constructor `Dog` (`Canis familiaris`) but not on the instance (`undefined`).

```quiz
id: cop-methods-shared
question: "You create 1,000 instances of a class with a `render()` method. How many copies of the `render` function exist?"
options:
  - text: "One — `render` lives on `Class.prototype`, shared by every instance"
    correct: true
  - "1,000 — each instance gets its own copy"
  - "1,001 — one per instance plus one on the class"
  - "None until `render` is first called"
explain: "An ordinary method is defined once on the class's prototype. All instances share it through their prototype link, so there is a single function. (A class-field arrow is the exception: it is built per instance, which is the memory cost noted earlier.)"
```

## instanceof is a chain walk

`rex instanceof Dog` returned `true` above, and it is not a special type check — it is the prototype chain again. `x instanceof C` asks a plain question: *is `C.prototype` anywhere on `x`'s prototype chain?* With inheritance, that makes a subclass an instance of its base too, because the base's prototype is further up the same chain:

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

`rex instanceof Dog` is `true` (one step up), and `rex instanceof Animal` is `true` as well, because `extends` links `Dog.prototype`'s own prototype to `Animal.prototype` — the third line proves that link directly. So `rex`'s chain is `rex` → `Dog.prototype` → `Animal.prototype` → `Object.prototype` → `null`, and `instanceof` finds both `Dog.prototype` and `Animal.prototype` on it. `extends` is prototype linking; `instanceof` is prototype searching. The class syntax from [[classes]] is a readable face on the mechanism from the last lesson.

```quiz
id: cop-instanceof
question: "`class Dog extends Animal {}`, and `rex = new Dog()`. Why is `rex instanceof Animal` true?"
options:
  - text: "`Animal.prototype` is on `rex`'s prototype chain, because `extends` links `Dog.prototype` up to it"
    correct: true
  - "`instanceof` checks the class name text for a match"
  - "Every object is an instance of every class"
  - "`rex` was constructed by `Animal`'s constructor directly"
explain: "`instanceof` walks the prototype chain looking for the right-hand side's `.prototype`. `extends` puts `Animal.prototype` above `Dog.prototype` on the chain, so both are found and both `instanceof` checks are true."
```

```mistakes
- **Believing each instance owns its methods.** Ordinary methods live once on `Class.prototype`; `instance.hasOwnProperty("method")` is `false`. Only fields set in the constructor (and field arrows) are own properties.
- **Reading a `static` through an instance.** A static is on the constructor: `Class.thing`, not `instance.thing`. Through an instance it is `undefined`.
- **Treating `instanceof` as a name check.** It is a prototype-chain search. Two different classes with the same name, or an object from another realm, break the name intuition but not the chain rule.
- **Assuming the emitted JavaScript still desugars to `Foo.prototype.bar = ...`.** Modern targets keep real `class` syntax in the output (TypeScript 7 no longer even offers an ES5 target). The prototype model is what `class` *means* at runtime, not a textual transform you will see in the emit.
```

## Practice

```task
id: cop-shared-method
title: Prove a method is shared, not owned
goal: |
  Work in `~/lab/this-prototypes-and-mixins`. Write `shared.ts` with a class `Widget` whose constructor sets `this.id` from a `number` argument and which has a method `render()`. Make two instances. Print, in order: whether the first instance owns `id` (`hasOwnProperty("id")`), whether it owns `render` (`hasOwnProperty("render")`), and whether both instances' prototypes are the same object (`Object.getPrototypeOf(a) === Object.getPrototypeOf(b)`).

  The output must be exactly:

  ```
  true
  false
  true
  ```
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - 'Set `this.id` in the constructor so it is an own property; define `render()` as a normal method so it lives on the prototype.'
  - '`a.hasOwnProperty("render")` is `false` because the method is shared on `Widget.prototype`.'
  - 'Both instances link to the same `Widget.prototype`, so the prototypes are `===`.'
checks:
  - name: Own field, shared method, shared prototype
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
  Still in `~/lab/this-prototypes-and-mixins`, write `counter.ts` with a class `Account` that has a `static count = 0`, increments `Account.count` in its constructor, and stores its own `owner` string. Create two accounts. Print `Account.count` (the static, shared across all instances), then print `instanceof` for one account against `Account`.

  The output must be exactly:

  ```
  2
  true
  ```
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - 'A `static count = 0` lives on `Account`; increment it with `Account.count++` in the constructor.'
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
