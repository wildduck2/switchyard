---
id: toprimitive-and-tostringtag
title: "toPrimitive and toStringTag"
summary: "Two more well-known symbols control how an object turns into a primitive and how it labels itself. `Symbol.toPrimitive` is the one method the runtime calls whenever your object is converted to a number, to a string or to a primitive with no preferred type, and a hint argument tells it which. `Symbol.toStringTag` sets the word inside the `[object Tag]` string that `Object.prototype.toString.call(x)` returns. This lesson implements both and watches `+obj`, template strings and the default `toString` go through them."
minutes: 25
objectives:
  - "Implement `[Symbol.toPrimitive]` and read its `number`, `string` or `default` hint"
  - "Control the result of `+obj`, a template string and `obj + \"\"` from one method"
  - "Set the `[object Tag]` label of an object with `[Symbol.toStringTag]`"
  - "Compare a custom tag with the built-in tags of `Array` and `Map`"
  - "Choose `toPrimitive` for conversion and `toStringTag` for labeling"
sources:
  - title: "MDN: Symbol.toPrimitive"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/toPrimitive
  - title: "MDN: Symbol.toStringTag"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/toStringTag
  - title: "MDN: Object.prototype.toString()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/toString
resources:
  - title: "MDN: JavaScript Data Types and Data Structures (Type Coercion)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Data_structures#type_coercion
    kind: docs
    note: "How the runtime turns an object into a primitive. It calls the `Symbol.toPrimitive` method first, then `valueOf()` and `toString()`, and a `Symbol.toPrimitive` method that returns an object causes a `TypeError`."
  - title: "MDN: Symbol.toPrimitive (Description)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/toPrimitive#description
    kind: reference
    note: "Which hint each kind of conversion passes, `\"number\"`, `\"string\"` or `\"default\"`. The branches in the first example of this lesson follow these rules."
---

## One method for every coercion

When JavaScript needs a primitive from your object, for arithmetic, a template string or a comparison, it calls the object's `[Symbol.toPrimitive]` method if it has one. It passes a hint that says which kind of primitive the place wants, `"number"`, `"string"` or `"default"`. The one method handles all three, and you decide what each returns:

```console runnable
$ mkdir -p ~/lab/symbols-and-well-known-symbols/coerce

$ cd ~/lab/symbols-and-well-known-symbols/coerce

$ cat > toprim.ts <<'EOF'
class Money {
  cents: number
  constructor(cents: number) {
    this.cents = cents
  }
  [Symbol.toPrimitive](hint: "number" | "string" | "default"): number | string {
    if (hint === "number") return this.cents
    if (hint === "string") return "$" + (this.cents / 100).toFixed(2)
    return "Money(" + this.cents + ")"
  }
}

const m = new Money(1999)
console.log(+m)
console.log(`${m}`)
console.log(m + "")
EOF

$ node toprim.ts
1999
$19.99
Money(1999)
```

The same object converts three ways and gives three results. `+m` is arithmetic, so the hint is `"number"` and the method returns the raw `this.cents`, `1999`. `` `${m}` `` is a template string, so the hint is `"string"` and you get the formatted `$19.99`. `m + ""` uses the binary `+` operator, which could mean addition or joining strings, so the hint is `"default"` and the method returns `Money(1999)`. Without `[Symbol.toPrimitive]`, the runtime falls back to `valueOf()` and `toString()`, and the three lines print `NaN`, `[object Object]` and `[object Object]`. With it, the object decides how it becomes a primitive.

```quiz
id: tpt-hint
question: "In `+money`, what hint does `[Symbol.toPrimitive]` receive?"
options:
  - text: "`\"number\"`, because the unary `+` converts its operand to a number"
    correct: true
  - "`\"string\"`, because `+` can join strings"
  - "`\"default\"`, because `+` could mean either addition or joining"
  - "No hint, because the unary `+` calls `valueOf()` directly"
explain: "The unary `+` operator converts to a number, so it passes the hint `\"number\"`. A template string passes `\"string\"`. The binary `+` and `==` pass `\"default\"`, because they could mean either arithmetic or joining strings."
```

## Labeling with `toStringTag`

The other symbol is `Symbol.toStringTag`. It does not change conversion. It sets the word that the runtime puts inside the `[object Tag]` string from `Object.prototype.toString`. By default, an instance of your own class is `[object Object]`, and a getter under `Symbol.toStringTag` replaces the tag:

```console runnable
$ cat > tostringtag.ts <<'EOF'
class Temperature {
  get [Symbol.toStringTag](): string {
    return "Temperature"
  }
}

console.log(Object.prototype.toString.call(new Temperature()))
console.log(Object.prototype.toString.call([]))
console.log(Object.prototype.toString.call(new Map()))
EOF

$ node tostringtag.ts
[object Temperature]
[object Array]
[object Map]
```

The custom class now reports `[object Temperature]`. The last two lines show the built-in tags. A `Map` is `[object Map]` because `Map.prototype` defines `[Symbol.toStringTag]` as `"Map"`, the same mechanism as `Temperature`. An array is `[object Array]` for a different reason. `Array` has no `Symbol.toStringTag`, and `Object.prototype.toString` gives arrays and a few other types that are older than symbols a special tag of their own. Some libraries test `Object.prototype.toString.call(x)` to recognize built-in types, but MDN calls this unreliable, because any object can set its own tag, as `Temperature` did.

```quiz
id: tpt-tag
question: "What does `[Symbol.toStringTag]` control?"
options:
  - text: "The word inside the `[object Tag]` string from `Object.prototype.toString`, because that method reads the tag"
    correct: true
  - "How the object converts to a number, because the tag is used in arithmetic"
  - "Whether the object is iterable, because the tag names its protocols"
  - "The string that `String(obj)` returns, because `String` reads the tag first"
explain: "`Symbol.toStringTag` sets the `Tag` in the `[object Tag]` string from `Object.prototype.toString.call(x)`. Conversion to a primitive is done by `Symbol.toPrimitive`, and iteration by `Symbol.iterator`. `String(obj)` calls `toString()` only when no `Symbol.toPrimitive` method returns first."
```

```mistakes
- **Confusing the two symbols.** `toPrimitive` controls conversion to a number, a string or a primitive with no preferred type, and `toStringTag` only sets the `[object Tag]` label. They solve different problems.
- **Forgetting the `default` hint.** `obj + x` and `obj == y` pass `"default"`, not `"number"` or `"string"`. Handle it, or those conversions get whatever your last branch returns.
- **Expecting `console.log` to print `[object Tag]`.** `console.log` uses Node's inspector, not `Object.prototype.toString`. For a class `T` whose tag getter returns `"Temperature"`, it prints `T [Temperature] {}`, the class name followed by the tag in brackets. When the tag matches the class name, as in the `Temperature` class above, it prints only `Temperature {}`. Only `Object.prototype.toString.call(x)` gives the `[object Tag]` form.
- **Returning an object from `toPrimitive`.** It must return a primitive. Returning an object throws `TypeError: Cannot convert object to primitive value` when the conversion happens.
```

## Practice

```task
id: tpt-duration
title: Coerce a duration two ways
goal: |
  Work in `~/lab/symbols-and-well-known-symbols/coerce`. Write `duration.ts` with two parts:

  - A class `Duration` with a field `seconds: number`, set with `this.seconds = seconds`, and a `[Symbol.toPrimitive]` method that returns `this.seconds` for the `"number"` hint and `` `${this.seconds}s` `` for any other hint.
  - An object `const d = new Duration(90)`, and two `console.log` calls that print `+d` and then `` `${d}` ``.

  The output of `node duration.ts` must be exactly:

  ```
  90
  90s
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols/coerce
hints:
  - 'Set the field explicitly with `this.seconds = seconds`.'
  - 'Branch on `hint === "number"`, and return the string form for every other hint.'
  - '`+d` passes the number hint, and a template string passes the string hint.'
checks:
  - name: The duration coerces to number and to string
    run: cd /home/learner/lab/symbols-and-well-known-symbols/coerce && node duration.ts
    expect: |
      90
      90s
solution: |
  cd ~/lab/symbols-and-well-known-symbols/coerce
  cat > duration.ts <<'EOF'
  class Duration {
    seconds: number
    constructor(seconds: number) {
      this.seconds = seconds
    }
    [Symbol.toPrimitive](hint: "number" | "string" | "default"): number | string {
      if (hint === "number") return this.seconds
      return `${this.seconds}s`
    }
  }

  const d = new Duration(90)
  console.log(+d)
  console.log(`${d}`)
  EOF
  node duration.ts
```

```task
id: tpt-tag-task
title: Give an object a custom tag
goal: |
  Work in `~/lab/symbols-and-well-known-symbols/coerce`. Write `tagged.ts` with two parts:

  - A class `Celsius` with a getter `get [Symbol.toStringTag]()` that returns `"Celsius"`.
  - A `console.log` that prints `Object.prototype.toString.call(new Celsius())`.

  The output of `node tagged.ts` must be exactly:

  ```
  [object Celsius]
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols/coerce
hints:
  - 'Use a getter, `get [Symbol.toStringTag]() { return "Celsius" }`.'
  - 'Read the tag with `Object.prototype.toString.call(instance)`.'
  - 'The result is `[object Celsius]`.'
checks:
  - name: The custom tag appears in toString
    run: cd /home/learner/lab/symbols-and-well-known-symbols/coerce && node tagged.ts
    expect: '[object Celsius]'
solution: |
  cd ~/lab/symbols-and-well-known-symbols/coerce
  cat > tagged.ts <<'EOF'
  class Celsius {
    get [Symbol.toStringTag](): string {
      return "Celsius"
    }
  }
  console.log(Object.prototype.toString.call(new Celsius()))
  EOF
  node tagged.ts
```
