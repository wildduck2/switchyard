---
id: accessors
title: "Accessors"
summary: "A getter and a setter let a property look like a plain field while running code on every read and write. Reading `obj.fahrenheit` calls one method and assigning `obj.fahrenheit = 212` calls another, so you can compute a value, validate an assignment or keep a hidden field in step. A getter with no setter is read-only, and writing to it is `TS2540`, the same error a `readonly` field gives. This lesson writes a get/set pair backed by a `#private` field and reads the declaration the compiler emits for it. It ends with the `accessor` keyword, which generates the getter, the setter and the backing field for you, and which plain `node` cannot run yet."
minutes: 22
objectives:
  - "Expose a computed property with a getter"
  - "Run code on assignment with a setter, including validation"
  - "Recognize that a getter with no setter is read-only (`TS2540`)"
  - "Read the property type the compiler records for a get/set pair"
  - "Declare an auto-accessor with `accessor` and run it with `tsx`"
sources:
  - title: "TypeScript Handbook: Getters / Setters"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#getters--setters
  - title: "MDN: get"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Functions/get
  - title: "MDN: set"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Functions/set
resources:
  - title: "TC39 decorators proposal: class auto-accessors"
    url: https://github.com/tc39/proposal-decorators#class-auto-accessors
    kind: reference
    note: "The JavaScript proposal the `accessor` keyword comes from. Unlike a regular field, an auto-accessor defines a getter and a setter on the class prototype."
  - title: "TypeScript 4.9 release notes: auto-accessors"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-9.html#auto-accessors-in-classes
    kind: reference
    note: "Where `accessor` arrived in TypeScript, as support for an upcoming ECMAScript feature, and how an auto-accessor de-sugars to a `get` and `set` pair over an unreachable private property."
---

## A property that runs code

A *getter* is a method you read like a field. Write `get name()` and callers use `obj.name` with no parentheses, while your method runs behind that access. The most common use is a value computed from other fields, so it is always current and never stored twice:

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

`Temp` stores only `#celsius`. The `fahrenheit` getter computes the Fahrenheit value on demand, and the `fahrenheit` setter takes an assigned Fahrenheit value and converts it back into `#celsius`. From outside, `t.fahrenheit` looks like a field. You read it and assign it with ordinary syntax, but every read and write runs your conversion. Set `212`, and reading it back gives `212`, because the setter stored `100` in `#celsius` and the getter turned it back. `#celsius` is the one source of truth, and the accessor is a computed view onto it. This file runs under `node`, because a getter, a setter and a `#private` field are all ordinary JavaScript.

## A setter can validate

The setter is a real method, so it can do more than store a value. It can reject bad input, clamp a range or log the change. That is the reason to wrap a field in a setter instead of exposing it directly:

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

`a.balance = 100` passes the check and stores `100`. `a.balance = -5` hits the `if (n < 0)` guard, which throws, so the `catch` prints `negative` and `#balance` keeps its valid value. The caller still writes `a.balance = ...` as if it were a plain field, and the validation runs on every write without showing at the call site. The field's rules live in one place, next to the field.

```quiz
id: ac-getter-is-a-call
question: "With a getter `get fahrenheit()`, what does reading `t.fahrenheit` without parentheses do?"
options:
  - text: "It calls the getter and returns its result, so it looks like a field but runs code"
    correct: true
  - "It returns the getter function, which you must then call"
  - "It reads a field named `fahrenheit` that the getter stored earlier"
  - "It throws, because a getter needs parentheses"
explain: "A getter is accessed like a property, without `()`. The access runs the getter body and yields its return value, so a computed value reads like a plain field. Adding `()` is the error `TS6234`."
```

## A getter with no setter is read-only

Omit the setter and the property becomes read-only. You can read it, but the compiler rejects any assignment with the same `TS2540` a `readonly` field gives:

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

`value` has a getter and no setter, so `r.value = 5` is `TS2540`, a write to a read-only property. Unlike a `readonly` field, a getter-only property refuses the write at runtime too, because there is no setter to call. Strict code, such as an ES module or the output of `tsc`, which adds `"use strict"`, throws `TypeError: Cannot set property value of #<Reading> which has only a getter`. A CommonJS script without `"use strict"` ignores the write, and `r.value` stays `10`. A getter-only accessor is a good way to publish derived state that only the class controls, since callers can read it and have no way to write it.

## The type the compiler records

A get/set pair presents one property to the outside world. Emit a declaration file and see how the compiler describes it:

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

The declaration keeps the pair, the getter with its return type `number`, inferred from the arithmetic, and the setter with its parameter type. To outside code, `fahrenheit` is a `number` property it can read and write, and the backing `#c` is invisible. The `#private;` line tells consumers that the class has a private field without naming it. That line matters, because a private field makes the class nominal. An object literal `{ fahrenheit: 5 }` has the right public shape, but assigning it to a `Temp` is `TS2741`, because a plain object has no `#c` field. If the setter's parameter has no annotation, the compiler takes its type from the getter, so `set fahrenheit(f)` would also give `f` the type `number`.

The getter and the setter may even use different types. A setter can accept a wider type and convert it, while the getter always hands back one type:

```console runnable
$ cat > size.ts <<'EOF'
class Size {
  #n = 0
  get value(): number { return this.#n }
  set value(v: number | string) { this.#n = Number(v) }
}
const s = new Size()
s.value = "42"
console.log(s.value + 1)
EOF

$ tsc --noEmit size.ts

$ node size.ts
43
```

The assignment `s.value = "42"` type-checks because the setter accepts `number | string`. The read `s.value + 1` is number arithmetic because the getter returns `number`, so the program prints `43`, not `"421"`.

## The auto-accessor

Sometimes you want a plain field now, with the option to add behavior to its reads and writes later. Writing the getter, the setter and the backing field by hand for that is a lot of boilerplate, and the `accessor` keyword generates all three for you:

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

`accessor label = "empty"` declares a property `label` that is a getter and a setter over a hidden backing field, all created for you. From outside it reads and writes like a field, printing `empty` and then `full`. The declaration file records it with the `accessor` keyword and the type `string`:

```console runnable
$ tsc --declaration --emitDeclarationOnly box.ts

$ cat box.d.ts
declare class Box {
    accessor label: string;
}
declare const b: Box;
```

The command that ran it was `tsx box.ts`, not `node`. Unlike a parameter property, `accessor` is not TypeScript syntax. It comes from a JavaScript proposal, the one that also brings decorators, so there is no type to strip, and `--erasableSyntaxOnly` accepts it. The problem is the engine. Node's JavaScript engine does not support auto-accessors yet, so type stripping passes the line through and the parser rejects it:

```console runnable
$ node box.ts
```
```text
SyntaxError: Unexpected identifier 'label'
```

`tsx` runs the file because it rewrites `accessor` into older JavaScript before Node sees it. `tsc` does the same when its target predates the feature, so compiling for `es2022` shows what the keyword stands for:

```console runnable
$ tsc --target es2022 box.ts

$ cat box.js
"use strict";
class Box {
    #label_accessor_storage = "empty";
    get label() { return this.#label_accessor_storage; }
    set label(value) { this.#label_accessor_storage = value; }
}
const b = new Box();
console.log(b.label);
b.label = "full";
console.log(b.label);
```

The one line became a private field, `#label_accessor_storage`, with a getter and a setter over it. With `--target esnext` the compiler leaves `accessor label` in place for an engine that understands it. An auto-accessor is useful when you want a field today and the option to intercept it later, mostly with decorators, which [[decorators-and-metadata]] covers. For a value you never need to compute or guard, a plain field is simpler.

```quiz
id: ac-auto-runner
question: "Why does `node box.ts` fail on `accessor label = \"empty\"` while `tsx box.ts` runs it?"
options:
  - text: "Because Node's engine cannot parse an `accessor` field yet, and `tsx` rewrites it into a getter and a setter over a private field"
    correct: true
  - "Because `accessor` is a type annotation, and `node` cannot strip it"
  - "Because `tsx` runs a newer JavaScript engine than `node` does"
  - "Because `node` refuses any class that has a getter or a setter"
explain: "`accessor` is JavaScript syntax from the decorators proposal, so type stripping leaves it in place, and Node's engine cannot parse it yet. `tsx` runs on the same engine but transforms the code first, turning the field into a getter, a setter and a private backing field, as `tsc --target es2022` does."
```

```mistakes
- **Calling a getter with parentheses.** A getter is read as `obj.value`, not `obj.value()`. With `()` you would call the getter's result, which is usually not a function. The compiler reports `TS6234` and asks whether you meant to use it without `()`.
- **Expecting a getter-only property to be assignable.** No setter means read-only, and a write is `TS2540`. Add a setter if callers must assign.
- **Doing heavy work in a getter.** A getter looks like a field, so callers assume it is cheap. Keep it fast. If it must do real work, make it a method with a verb for a name.
- **Running an `accessor` field with `node`.** Node's engine cannot parse it yet and stops with a `SyntaxError`. Use `tsx`, or compile with a target such as `es2022`.
```

## Practice

```task
id: ac-celsius
title: A temperature with a validating setter
goal: |
  Work in `~/lab/classes/accessors`. Write `thermostat.ts` with a class `Thermostat` that stores `#celsius = 20` and exposes a `celsius` getter and setter. The setter must throw for a value below `-273` and store any other value. Set it to `25` and print it. Then try to set `-300` inside a `try/catch` and print the caught error message.

  Running it must print exactly:

  ```
  25
  too cold
  ```
setup: |
  mkdir -p /home/learner/lab/classes/accessors
hints:
  - 'Back the property with a `#celsius` field and expose `get celsius()` and `set celsius(n: number)`.'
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
  Still in `~/lab/classes/accessors`, write `circle.ts` with a class `Circle` whose constructor takes a `radius` and stores it in a `#radius` field. Add an `area` getter that returns `Math.PI * this.#radius * this.#radius`, and give it no setter, so the property is read-only. Create a circle of radius `2` and print its area.

  The file must type-check, and running it must print exactly:

  ```
  12.566370614359172
  ```
setup: |
  mkdir -p /home/learner/lab/classes/accessors
hints:
  - 'Give `area` a getter and no setter, because a getter alone is read-only.'
  - 'Store `#radius` from the constructor parameter. A `#private` field assigned in the constructor runs under `node`.'
  - 'Use `Math.PI` for the constant.'
checks:
  - name: area is a getter with no setter, so it is read-only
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
