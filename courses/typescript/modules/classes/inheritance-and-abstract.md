---
id: inheritance-and-abstract
title: "Inheritance and abstract"
summary: "A class can `extend` another, inheriting its fields and methods and adding or replacing its own. A derived class's constructor must call `super(...)` before it touches `this`. Overriding a base method is clearer when you mark it `override`, and with `noImplicitOverride` the compiler requires the keyword, so a rename in the base class cannot break the link without an error. An `abstract` class is a base that cannot be instantiated. Its `abstract` methods have no body, and every concrete subclass must implement them, so `new AbstractThing()` is `TS2511` and a subclass that skips a method is `TS2515`. This lesson builds a small hierarchy, calls `super`, declares an abstract base and reads each error the rules raise."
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
    note: "The runtime `extends` that inheritance compiles to. TypeScript adds its checks on top of this JavaScript, for the order of `super`, for abstract members and for `override`."
---

## Extending a class

`class B extends A` makes `B` a subclass of `A`. Every field and method of `A` is part of `B`, and `B` adds its own or replaces what it inherits. A derived class's constructor must call `super(...)`, which runs the base constructor, before it reads or writes `this`. In a derived class the base constructor creates the object, so `this` does not exist until `super(...)` returns:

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

`Dog extends Animal`, so a `Dog` has `name` and `speak`. `Dog`'s constructor calls `super(name)` first, which hands the name to `Animal`'s constructor, and that stores it in the `protected name` field. Because the field is `protected`, `Dog`'s own `speak` can read `this.name`, while outside code could not, as the access-modifiers lesson showed. `Dog` then *overrides* `speak`, replacing the inherited version with its own. `d.speak()` runs `Dog`'s version and prints `Rex barks`. The file uses a parameter property, so it runs under `tsx`, as the fields-and-constructors lesson explained.

## super must come first

Use `this` before calling `super`, or forget `super` entirely, and the compiler stops you, because a derived object does not exist until the base constructor has run:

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

There are two errors, both about order. `TS2377` says this derived constructor never calls `super` at all, and `TS17009` says it touches `this.name` before any `super` call. JavaScript enforces the same rule at runtime. Plain JavaScript that sets `this.x` before `super()` throws `ReferenceError: Must call super constructor in derived class before accessing 'this' or returning from derived constructor`. The fix is one line. Start the constructor with `super(...)`, passing whatever the base constructor needs, and only then use `this`.

```quiz
id: ia-super-first
question: "Why must a derived class's constructor call `super(...)` before using `this`?"
options:
  - text: "Because the base constructor creates the object `this` refers to, so `this` does not exist until `super(...)` returns"
    correct: true
  - "Because `super(...)` resets every field, so anything set before it would be lost"
  - "Because of a TypeScript style rule, while JavaScript itself allows either order"
  - "Because `this` points at the base class until `super(...)` switches it to the subclass"
explain: "In a derived class the base constructor creates the object, so `this` is uninitialized until `super(...)` returns. TypeScript reports `TS17009`, and JavaScript throws a `ReferenceError` if the code runs anyway."
```

## override and the rename trap

Marking an overriding method with `override` does more than document it. With `noImplicitOverride` on, the compiler requires the keyword on any method that replaces a base method:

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

`TS4114` asks for the keyword. Add `override` before `greet` in `Sub` and it compiles. The keyword pays off on a rename. An `override` method must match a method in the base class, so if `Base.greet` is later renamed to `hello`, the compiler flags the `override greet` left behind in `Sub`:

```console runnable
$ cat > renamed.ts <<'EOF'
class Base {
  hello() { return "base" }
}
class Sub extends Base {
  override greet() { return "sub" }
}
EOF

$ tsc --noEmit renamed.ts
renamed.ts(5,12): error TS4113: This member cannot have an 'override' modifier because it is not declared in the base class 'Base'.
```

`TS4113` fires even without the flag, because the compiler checks every `override` it sees. Without the keyword, `Sub.greet` would turn into a new method that nobody calls, a bug with no error. That is why `noImplicitOverride` matters. It makes sure every override carries the keyword, so every override is checked. The option is not part of `strict`, so a project turns it on in its `tsconfig.json`.

## Abstract classes

An `abstract` class is a base meant only to be extended, never instantiated on its own. It can declare `abstract` members, methods or fields with a type but no body or value, and every concrete subclass must implement them. It fits a family like shapes, where every shape has an `area` but there is no such thing as a generic shape:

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

`Shape` is `abstract` and declares `abstract area(): number` with no body. It also has a concrete `describe` method that calls `this.area()`, trusting that any real subclass supplies one. `Square` extends it and implements `area`, so `new Square(3)` works. `sq.area()` is `9`, and the inherited `describe` uses it to print `area is 9`. The abstract base defines the shared behavior once, and each subclass fills in the one piece only it knows.

## The two abstract walls

Two rules make abstract classes safe, and each has its own error. First, you cannot instantiate an abstract class directly. It is incomplete by design:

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

`TS2511` forbids `new Shape()`. The `abstract` keyword on the class is what forbids it, so even an abstract class with no abstract members cannot be instantiated. Here the rule also protects you at runtime. An abstract member is erased on compile, so an instance would have no `area` method at all, and calling it would throw `TypeError: s.area is not a function`. Second, a non-abstract subclass must implement every abstract member, or it is not concrete either:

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

`TS2515` says that `Dot` claims to be a concrete `Shape` but never implements `area`. Give it an `area` method and the error clears. Together, `TS2511` and `TS2515` guarantee that every object you can create has every abstract member filled in.

```quiz
id: ia-abstract-instantiate
question: "`abstract class Shape { abstract area(): number }`. What does `new Shape()` produce?"
options:
  - text: "`TS2511`, because an abstract class cannot be instantiated"
    correct: true
  - "A `Shape` whose `area` returns `undefined`, since the method has no body"
  - "An ordinary `Shape`, because `abstract` only restricts subclasses"
  - "`TS2515`, because `Shape` does not implement `area`"
explain: "The `abstract` modifier forbids instances, so `new Shape()` is `TS2511`. You instantiate a concrete subclass that implements the abstract members instead. `TS2515` is the different error a subclass gets for leaving one unimplemented."
```

```mistakes
- **Using `this` before `super` in a derived constructor.** The base creates the object first, so touching `this` early is `TS17009`, and omitting `super` is `TS2377`. Call `super(...)` before any line that uses `this`.
- **Renaming a base method without `override` protection.** Without the keyword, an orphaned subclass method becomes a new method, and the override is lost with no error. Turn on `noImplicitOverride` and mark every override.
- **Trying to instantiate an abstract class.** `new Shape()` is `TS2511`. Instantiate a concrete subclass that implements every abstract member.
- **Leaving an abstract member unimplemented in a concrete subclass.** That is `TS2515`. Either implement it or mark the subclass `abstract` too, and let a further subclass finish it.
```

## Practice

```task
id: ia-shapes
title: An abstract shape and two subclasses
goal: |
  Work in `~/lab/classes/inheritance-and-abstract`. Write `shapes.ts` with an `abstract class Shape` that declares `abstract area(): number` and has a concrete method `report()` returning `"area: " + this.area()`. Add two concrete subclasses: `Square`, constructed from a `side`, and `Rect`, constructed from `width` and `height`, each implementing `area()`. Print the `report()` of a `Square(4)` and a `Rect(2, 5)`.

  Run it with `tsx`, so parameter properties are fine. The output must be exactly:

  ```
  area: 16
  area: 10
  ```
setup: |
  mkdir -p /home/learner/lab/classes/inheritance-and-abstract
hints:
  - 'Declare `abstract area(): number` in `Shape`, and let each subclass supply its own `area`.'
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
  Still in `~/lab/classes/inheritance-and-abstract`, write `direct.ts` with an `abstract class Vehicle` that declares `abstract wheels(): number`. Then try to create one directly with `new Vehicle()`.

  Confirm the compiler rejects it. `tsc --noEmit direct.ts` must report a `TS2511` error.
setup: |
  mkdir -p /home/learner/lab/classes/inheritance-and-abstract
hints:
  - 'Mark the class `abstract` and give it an `abstract wheels(): number`.'
  - 'The last line is `new Vehicle()`, the move the rule forbids.'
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
