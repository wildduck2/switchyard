---
id: inheritance-and-abstract
title: "Inheritance and abstract"
summary: "A class can `extend` another, inheriting its fields and methods and adding or replacing its own. A derived class's constructor must call `super(...)` before it touches `this`, and overriding a base method is clearer when you mark it `override` — with `noImplicitOverride` the compiler requires the keyword and catches a rename that silently breaks the link. An `abstract` class is a base that cannot be instantiated: it can declare `abstract` methods with no body that every concrete subclass must implement, so `new AbstractThing()` is `TS2511` and a subclass that skips a method is `TS2515`. This lesson builds a small hierarchy, calls `super`, declares an abstract base, and reads each error the rules raise."
minutes: 25
objectives:
  - "Extend a class and inherit its members"
  - "Call `super(...)` in a derived constructor before using `this`"
  - "Override a base method and mark it with `override`"
  - "Declare an `abstract` class and `abstract` methods"
  - "Read the `TS2511` and `TS2515` errors around abstract classes"
sources:
  - title: "TypeScript Handbook: extends Clauses"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#extends-clauses
  - title: "TypeScript Handbook: Abstract Classes and Members"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#abstract-classes-and-members
  - title: "MDN: super"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/super
resources:
  - title: "TypeScript Handbook: Overriding Methods"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#overriding-methods
    kind: docs
    note: "The `override` keyword and the `noImplicitOverride` option this lesson uses, with the reason the keyword protects you when a base method is renamed."
  - title: "MDN: extends"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/extends
    kind: reference
    note: "The runtime `extends` that inheritance compiles to. TypeScript adds the type checking — `super` ordering, abstract members, override — on top of this JavaScript."
---

## Extending a class

`class B extends A` makes `B` a subclass of `A`: every field and method of `A` is part of `B`, and `B` adds its own or replaces what it inherits. A derived class's constructor must call `super(...)` — which runs the base constructor — **before** it reads or writes `this`, because `this` is not fully built until the base has set it up:

```console runnable
$ mkdir -p ~/lab/classes/inheritance-and-abstract

$ cd ~/lab/classes/inheritance-and-abstract

$ cat > animals.ts <<'EOF'
class Animal {
  constructor(protected name: string) {}
  speak() {
    return this.name + " makes a sound"
  }
}
class Dog extends Animal {
  constructor(name: string) {
    super(name)
  }
  override speak() {
    return this.name + " barks"
  }
}
const d = new Dog("Rex")
console.log(d.speak())
EOF

$ tsx animals.ts
Rex barks
```

`Dog extends Animal`, so a `Dog` has `name` and `speak`. `Dog`'s constructor calls `super(name)` first, handing the name to `Animal`'s constructor, which stores it in the `protected name` field — and because it is `protected`, `Dog`'s own `speak` can read `this.name`, where outside code could not (the `protected` rule from earlier in this module). `Dog` then **overrides** `speak`, replacing the inherited version with its own. `d.speak()` runs `Dog`'s version and prints `Rex barks`. (The file uses a parameter property, so it runs under `tsx`, as the fields-and-constructors lesson explained.)

## super must come first

Reach for `this` before calling `super`, or forget `super` entirely, and the compiler stops you — a derived object does not exist until the base constructor has run:

```console runnable
$ cat > nosuper.ts <<'EOF'
class Animal {
  constructor(public name: string) {}
}
class Cat extends Animal {
  constructor() {
    this.name = "cat"
  }
}
EOF

$ tsc --noEmit nosuper.ts
nosuper.ts(5,3): error TS2377: Constructors for derived classes must contain a 'super' call.
nosuper.ts(6,5): error TS17009: 'super' must be called before accessing 'this' in the constructor of a derived class.
```

Two errors, both about order. `TS2377` — this derived constructor never calls `super` at all. `TS17009` — it touches `this.name` before any `super` call. The fix is one line: start the constructor with `super(...)`, passing whatever the base constructor needs, and only then use `this`.

```quiz
id: ia-super-first
question: "Why must a derived class's constructor call `super(...)` before using `this`?"
options:
  - text: "The base constructor builds the part of the object `this` refers to; until it runs, `this` is not ready"
    correct: true
  - "`super` is optional; the order never matters"
  - "`this` is a reserved word that `super` unlocks"
  - "It is a style rule with no runtime effect"
explain: "A derived instance is initialized by the base constructor first. Accessing `this` before `super` means reading an object that is not yet set up, so TypeScript (and JavaScript) forbid it."
```

## override, and the rename trap

Marking an overriding method with `override` is more than documentation. Turn on `noImplicitOverride` and the compiler *requires* the keyword on any method that replaces a base method — which means if someone later renames the base method, the now-orphaned subclass method is caught instead of silently becoming a new, unrelated method:

```console runnable
$ cat > implicit.ts <<'EOF'
class Base {
  greet() { return "base" }
}
class Sub extends Base {
  greet() { return "sub" }
}
EOF

$ tsc --noEmit --noImplicitOverride implicit.ts
implicit.ts(5,3): error TS4114: This member must have an 'override' modifier because it overrides a member in the base class 'Base'.
```

`TS4114` asks for the keyword. Add `override` before `greet` in `Sub` and it compiles. The payoff: if `Base.greet` is later renamed to `hello`, the `override greet` in `Sub` no longer overrides anything, and the compiler flags *that* — whereas without the keyword, `Sub.greet` would quietly turn into a brand-new method that nobody calls, a bug with no error. `noImplicitOverride` is one of the settings [[tsconfig-in-depth]] recommends turning on.

## Abstract classes

An `abstract` class is a base meant only to be extended, never instantiated on its own. It can declare `abstract` members — methods or fields with a signature but no body — that every concrete subclass is obliged to implement. It is the tool for "every shape has an `area`, but there is no such thing as a generic shape":

```console runnable
$ cat > shapes.ts <<'EOF'
abstract class Shape {
  abstract area(): number
  describe() {
    return "area is " + this.area()
  }
}
class Square extends Shape {
  constructor(private side: number) {
    super()
  }
  area() {
    return this.side * this.side
  }
}
const sq = new Square(3)
console.log(sq.area())
console.log(sq.describe())
EOF

$ tsx shapes.ts
9
area is 9
```

`Shape` is `abstract` and declares `abstract area(): number` — no body. It *also* has a concrete `describe` method that calls `this.area()`, trusting that any real subclass supplies one. `Square` extends it and implements `area`, so `new Square(3)` works: `sq.area()` is `9`, and the inherited `describe` uses it to print `area is 9`. The abstract base defined the shared behavior once; each subclass fills in the one piece only it knows.

## The two abstract walls

Two rules make abstract classes safe, and each has its own error. First, you cannot instantiate an abstract class directly — it is incomplete by design:

```console runnable
$ cat > new-abstract.ts <<'EOF'
abstract class Shape {
  abstract area(): number
}
const s = new Shape()
EOF

$ tsc --noEmit new-abstract.ts
new-abstract.ts(4,11): error TS2511: Cannot create an instance of an abstract class.
```

`TS2511` — `new Shape()` is forbidden because `Shape.area` has no implementation; an instance would have a method that does nothing. Second, a non-abstract subclass must implement every abstract member, or it is not concrete either:

```console runnable
$ cat > incomplete.ts <<'EOF'
abstract class Shape {
  abstract area(): number
}
class Dot extends Shape {
}
EOF

$ tsc --noEmit incomplete.ts
incomplete.ts(4,7): error TS2515: Non-abstract class 'Dot' does not implement inherited abstract member area from class 'Shape'.
```

`TS2515` — `Dot` claims to be a concrete `Shape` but never implements `area`, so it is not actually usable. Give it an `area` method and the error clears. Together, `TS2511` and `TS2515` guarantee that every object you can actually create has every abstract member filled in.

```quiz
id: ia-abstract-instantiate
question: "`abstract class Shape { abstract area(): number }`. What does `new Shape()` produce?"
options:
  - text: "`TS2511` — an abstract class cannot be instantiated"
    correct: true
  - "A `Shape` whose `area` returns `undefined`"
  - "Nothing; abstract classes instantiate normally"
  - "`TS2515`"
explain: "An abstract class is incomplete — `area` has no body — so creating an instance is `TS2511`. You instantiate a concrete subclass that implements the abstract members instead. `TS2515` is the different error a subclass gets for leaving one unimplemented."
```

```mistakes
- **Using `this` before `super` in a derived constructor.** The base builds the object first; touching `this` early is `TS17009`, and omitting `super` is `TS2377`. Call `super(...)` on the first line.
- **Renaming a base method without `override` protection.** Without `noImplicitOverride`, an orphaned subclass method silently becomes a new method and the override is lost with no error. Turn the option on and mark overrides.
- **Trying to instantiate an abstract class.** `new Shape()` is `TS2511`. Instantiate a concrete subclass that implements every abstract member.
- **Leaving an abstract member unimplemented in a concrete subclass.** That is `TS2515`. Either implement it, or mark the subclass `abstract` too and let a further subclass finish it.
```

## Practice

```task
id: ia-shapes
title: An abstract shape and two subclasses
goal: |
  Work in `~/lab/classes/inheritance-and-abstract`. Write `shapes.ts` with an `abstract class Shape` that declares `abstract area(): number` and has a concrete method `report()` returning `"area: " + this.area()`. Add two concrete subclasses: `Square`, constructed from a `side`, and `Rect`, constructed from `width` and `height`, each implementing `area()`. Print the `report()` of a `Square(4)` and a `Rect(2, 5)`.

  Run it with `tsx` (parameter properties are fine). The output must be exactly:

  ```
  area: 16
  area: 10
  ```
setup: |
  mkdir -p /home/learner/lab/classes/inheritance-and-abstract
hints:
  - 'Declare `abstract area(): number` in `Shape`; each subclass supplies its own `area`.'
  - 'Each subclass constructor calls `super()` before anything else.'
  - '`report()` lives on `Shape` and calls `this.area()`, which the subclass fills in.'
checks:
  - name: Shape is abstract with an abstract area method
    run: cd /home/learner/lab/classes/inheritance-and-abstract && grep -qE 'abstract class Shape' shapes.ts && grep -qE 'abstract area' shapes.ts && echo ok
    expect: ok
  - name: Both reports print
    run: cd /home/learner/lab/classes/inheritance-and-abstract && tsx shapes.ts
    expect: |
      area: 16
      area: 10
solution: |
  cd ~/lab/classes/inheritance-and-abstract
  cat > shapes.ts <<'EOF'
  abstract class Shape {
    abstract area(): number
    report() {
      return "area: " + this.area()
    }
  }
  class Square extends Shape {
    constructor(private side: number) {
      super()
    }
    area() {
      return this.side * this.side
    }
  }
  class Rect extends Shape {
    constructor(private width: number, private height: number) {
      super()
    }
    area() {
      return this.width * this.height
    }
  }
  console.log(new Square(4).report())
  console.log(new Rect(2, 5).report())
  EOF
  tsx shapes.ts
```

```task
id: ia-cannot-instantiate
title: Prove an abstract class cannot be instantiated
goal: |
  Still in `~/lab/classes/inheritance-and-abstract`, write `direct.ts` with an `abstract class Vehicle` that declares `abstract wheels(): number`, and then try to create one directly with `new Vehicle()`.

  Confirm the compiler rejects it: `tsc --noEmit direct.ts` must report a `TS2511` error.
setup: |
  mkdir -p /home/learner/lab/classes/inheritance-and-abstract
hints:
  - 'Mark the class `abstract` and give it an `abstract wheels(): number`.'
  - 'The last line is `new Vehicle()` — the move the rule forbids.'
  - 'Grep the compiler output for `TS2511`.'
checks:
  - name: Instantiating the abstract class is a TS2511 error
    run: cd /home/learner/lab/classes/inheritance-and-abstract && tsc --noEmit direct.ts 2>&1 | grep -q 'TS2511' && echo caught
    expect: caught
solution: |
  cd ~/lab/classes/inheritance-and-abstract
  cat > direct.ts <<'EOF'
  abstract class Vehicle {
    abstract wheels(): number
  }
  const v = new Vehicle()
  EOF
  tsc --noEmit direct.ts 2>&1 | grep 'TS2511'
```
