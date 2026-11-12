---
id: accessors
title: "Accessors"
summary: "A getter and a setter let a property look like a plain field while running code on every read and write: `obj.fahrenheit` calls a method, and `obj.fahrenheit = 212` calls another, so you can compute a value, validate an assignment, or keep a hidden field in step. A getter with no setter is read-only, and writing to it is `TS2540`, the same error a `readonly` field gives. This lesson writes a get/set pair backed by a `#private` field, reads the clean property type the compiler records for the pair, and meets the `accessor` keyword — the auto-accessor that generates the whole get/set/backing-field trio for you, at the cost of being non-erasable syntax `node` cannot strip."
minutes: 22
objectives:
  - "Expose a computed property with a getter"
  - "Run code on assignment with a setter, including validation"
  - "Recognize that a getter with no setter is read-only (`TS2540`)"
  - "Read the property type the compiler records for a get/set pair"
  - "Declare an auto-accessor with `accessor`, and run it with `tsx`"
sources:
  - title: "TypeScript Handbook: Getters / Setters"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#getters--setters
  - title: "MDN: get"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Functions/get
  - title: "MDN: set"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Functions/set
resources:
  - title: "MDN: Classes — auto-accessors"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/Public_class_fields#accessor_fields
    kind: docs
    note: "The runtime feature behind the `accessor` keyword: a field declaration that generates a getter, a setter and a private backing store, which this lesson shows TypeScript types."
  - title: "TypeScript 4.9 release notes: auto-accessors"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-9.html#auto-accessors-in-classes
    kind: reference
    note: "Where `accessor` landed in TypeScript, with the detail that it compiles to a get/set pair over a private field — non-erasable syntax, which is why `node` alone cannot run it."
---

## A property that runs code

A **getter** is a method you read like a field. Write `get name()` and callers use `obj.name` with no parentheses — but behind that access, your method runs. The most common use is a value computed from other fields, so it is always current and never stored twice:

```console runnable
$ mkdir -p ~/lab/classes/accessors

$ cd ~/lab/classes/accessors

$ cat > temp.ts <<'EOF'
class Temp {
  #celsius = 0
  get fahrenheit() {
    return this.#celsius * 9 / 5 + 32
  }
  set fahrenheit(f: number) {
    this.#celsius = (f - 32) * 5 / 9
  }
}
const t = new Temp()
t.fahrenheit = 212
console.log(t.fahrenheit)
console.log(t.fahrenheit === 212)
EOF

$ node temp.ts
212
true
```

`Temp` stores only `#celsius`. The `fahrenheit` **getter** computes the Fahrenheit value on demand; the `fahrenheit` **setter** takes an assigned Fahrenheit value and converts it back into `#celsius`. From outside, `t.fahrenheit` looks exactly like a field — you read it and assign it with ordinary syntax — but every read and write runs your conversion. Set `212`, and reading back gives `212`, because the setter stored `100` in `#celsius` and the getter turned it back. There is one source of truth, `#celsius`, and the accessor is a computed view onto it. (This file runs under `node`: a getter, a setter, and a `#private` field are all ordinary JavaScript.)

## A setter can validate

Because the setter is a real method, it can do more than store — it can reject bad input, clamp a range, or log. This is the reason to wrap a field in a setter rather than exposing it directly:

```console runnable
$ cat > account.ts <<'EOF'
class Account {
  #balance = 0
  get balance() {
    return this.#balance
  }
  set balance(n: number) {
    if (n < 0) throw new Error("negative")
    this.#balance = n
  }
}
const a = new Account()
a.balance = 100
console.log(a.balance)
try {
  a.balance = -5
} catch (e) {
  console.log((e as Error).message)
}
EOF

$ node account.ts
100
negative
```

`a.balance = 100` passes the check and stores `100`. `a.balance = -5` hits the `if (n < 0)` guard, which throws, so the `catch` prints `negative` and `#balance` is never corrupted. The caller still writes `a.balance = ...` as if it were a plain field; the validation is invisible at the call site but always enforced. That is the value of a setter: the field's rules live in one place, next to the field.

```quiz
id: ac-getter-is-a-call
question: "With a getter `get fahrenheit()`, what does reading `t.fahrenheit` (no parentheses) do?"
options:
  - text: "Calls the getter method and returns its result — it looks like a field but runs code"
    correct: true
  - "Returns a function you must then call"
  - "Reads a stored field named `fahrenheit`"
  - "Throws, because a getter needs parentheses"
explain: "A getter is accessed like a property, without `()`. The access runs the getter body and yields its return value, so a computed value can masquerade as a plain field."
```

## A getter with no setter is read-only

Omit the setter and the property becomes read-only: readable, but any assignment is rejected at compile time — with the very same `TS2540` a `readonly` field gives:

```console runnable
$ cat > reading.ts <<'EOF'
class Reading {
  #v = 10
  get value() {
    return this.#v
  }
}
const r = new Reading()
r.value = 5
EOF

$ tsc --noEmit reading.ts
reading.ts(8,3): error TS2540: Cannot assign to 'value' because it is a read-only property.
```

`value` has a getter and no setter, so `r.value = 5` is `TS2540` — "read-only property." This is often exactly what you want: expose a computed value for reading, but give callers no way to write it. A getter-only accessor is the natural way to publish derived state that the class alone controls.

## The type the compiler records

A get/set pair presents one property to the outside world, and the compiler records it as one property with a type. Emit a declaration and read it:

```console runnable
$ cat > dts.ts <<'EOF'
class Temp {
  #c = 0
  get fahrenheit() { return this.#c * 9 / 5 + 32 }
  set fahrenheit(f: number) { this.#c = (f - 32) * 5 / 9 }
}
EOF

$ tsc --declaration --emitDeclarationOnly dts.ts

$ cat dts.d.ts
declare class Temp {
    #private;
    get fahrenheit(): number;
    set fahrenheit(f: number);
}
```

The declaration shows the getter's return type (`number`, inferred from the arithmetic) and the setter's parameter type. The `#private` line is the compiler telling consumers the class has some private field without naming it — a `#` field is genuinely hidden, even from the type. To outside code, `fahrenheit` is a writable `number` property; the backing `#c` is invisible.

## The auto-accessor

When all you want is a field whose reads and writes *could* later gain behavior, writing the getter, the setter, and the backing field by hand is a lot of boilerplate. The `accessor` keyword generates all three for you:

```console runnable
$ cat > box.ts <<'EOF'
class Box {
  accessor label = "empty"
}
const b = new Box()
console.log(b.label)
b.label = "full"
console.log(b.label)
EOF

$ tsx box.ts
empty
full
```

`accessor label = "empty"` declares a property `label` that is really a getter and a setter over a hidden backing field, created for you. From outside it reads and writes like a field — `empty`, then `full`. Its type shows the generated pair in a declaration:

```console runnable
$ tsc --declaration --emitDeclarationOnly box.ts

$ cat box.d.ts
declare class Box {
    accessor label: string;
}
```

Notice the command that ran it: `tsx box.ts`, not `node`. Like a parameter property, the `accessor` keyword is **non-erasable** — it expands into a get/set pair and a private field, which stripping cannot generate. So `node box.ts` cannot run it; `tsx`, which transforms, can. The auto-accessor earns its place when you want a field today and the option to intercept it tomorrow — most useful with decorators, the subject of [[decorators-and-metadata]]. For a value you never need to compute or guard, a plain field is simpler.

```quiz
id: ac-auto-runner
question: "Why does `node box.ts` fail on `accessor label = \"empty\"` while `tsx box.ts` runs it?"
options:
  - text: "`accessor` expands into a getter, setter and backing field — non-erasable syntax that `node` cannot strip but `tsx` transforms"
    correct: true
  - "`accessor` is a type annotation `node` cannot parse"
  - "`tsx` is a newer `node`"
  - "The file has a syntax error only `node` catches"
explain: "An auto-accessor is generated code, like a parameter property. Node's strip-only mode removes types but cannot synthesize the get/set/backing-field trio; `tsx` does a full transform and can."
```

```mistakes
- **Calling a getter with parentheses.** A getter is read as `obj.value`, not `obj.value()`. With `()` you call the *result*, which is usually not a function.
- **Expecting a getter-only property to be assignable.** No setter means read-only; a write is `TS2540`. Add a setter if callers must assign.
- **Doing heavy work in a getter.** A getter looks like a field, so callers assume it is cheap. Keep it fast; if it must do real work, make it a method named like an action.
- **Running an `accessor` field with `node`.** It is non-erasable, like a parameter property. Use `tsx` or compile first.
```

## Practice

```task
id: ac-celsius
title: A temperature with a validating setter
goal: |
  Work in `~/lab/classes/accessors`. Write `thermostat.ts` with a class `Thermostat` that stores `#celsius = 20` and exposes a `celsius` getter and setter. The setter must reject a value below `-273` by throwing; otherwise it stores the value. Set it to `25`, print it, then try to set `-300` in a `try/catch` and print the caught error message.

  Running it must print exactly:

  ```
  25
  too cold
  ```
setup: |
  mkdir -p /home/learner/lab/classes/accessors
hints:
  - 'Back the property with a `#celsius` field and expose `get celsius()` / `set celsius(n: number)`.'
  - 'In the setter, `if (n < -273) throw new Error("too cold")`.'
  - 'A get/set pair over a `#private` field runs under `node`.'
checks:
  - name: It uses a getter and a setter
    run: cd /home/learner/lab/classes/accessors && grep -qE 'get celsius' thermostat.ts && grep -qE 'set celsius' thermostat.ts && echo ok
    expect: ok
  - name: It stores a valid value and rejects a cold one
    run: cd /home/learner/lab/classes/accessors && node thermostat.ts
    expect: |
      25
      too cold
solution: |
  cd ~/lab/classes/accessors
  cat > thermostat.ts <<'EOF'
  class Thermostat {
    #celsius = 20
    get celsius() {
      return this.#celsius
    }
    set celsius(n: number) {
      if (n < -273) throw new Error("too cold")
      this.#celsius = n
    }
  }
  const t = new Thermostat()
  t.celsius = 25
  console.log(t.celsius)
  try {
    t.celsius = -300
  } catch (e) {
    console.log((e as Error).message)
  }
  EOF
  node thermostat.ts
```

```task
id: ac-readonly-getter
title: A read-only computed property
goal: |
  Still in `~/lab/classes/accessors`, write `circle.ts` with a class `Circle` whose constructor takes a `radius` and stores it in a `#radius` field. Add an `area` **getter with no setter** — that is what makes the property read-only — returning `Math.PI * #radius * #radius`. Create a circle of radius `2` and print its area.

  The file must type-check, and running it must print exactly:

  ```
  12.566370614359172
  ```
setup: |
  mkdir -p /home/learner/lab/classes/accessors
hints:
  - 'Give `area` a getter and no setter — a getter alone is read-only.'
  - 'Store `#radius` from the constructor parameter; a `#private` field assigned in the constructor runs under `node`.'
  - 'Use `Math.PI` for the constant.'
checks:
  - name: area is a getter with no setter (read-only by construction)
    run: cd /home/learner/lab/classes/accessors && grep -qE 'get area' circle.ts && ! grep -qE 'set area' circle.ts && echo ok
    expect: ok
  - name: The area prints for radius 2
    run: cd /home/learner/lab/classes/accessors && tsc --noEmit circle.ts && node circle.ts
    expect: "12.566370614359172"
solution: |
  cd ~/lab/classes/accessors
  cat > circle.ts <<'EOF'
  class Circle {
    #radius: number
    constructor(radius: number) {
      this.#radius = radius
    }
    get area() {
      return Math.PI * this.#radius * this.#radius
    }
  }
  const c = new Circle(2)
  console.log(c.area)
  EOF
  tsc --noEmit circle.ts
  node circle.ts
```
