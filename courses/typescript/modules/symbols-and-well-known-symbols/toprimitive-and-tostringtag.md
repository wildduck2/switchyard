---
id: toprimitive-and-tostringtag
title: "toPrimitive and toStringTag"
summary: "Two more well-known symbols control how an object collapses to a primitive and how it labels itself. `Symbol.toPrimitive` is the single method the runtime calls whenever your object is coerced — to a number, a string, or in a default context — and it receives a hint telling it which. `Symbol.toStringTag` sets the word that appears inside `Object.prototype.toString.call(x)`, the `[object Tag]` form. This lesson implements both and watches `+obj`, template strings, and the default `toString` each route through them."
minutes: 25
objectives:
  - "Implement `[Symbol.toPrimitive]` and read the `number`/`string`/`default` hint"
  - "Control the result of `+obj`, a template string, and `obj + \"\"` from one method"
  - "Set an object's `[object Tag]` label with `[Symbol.toStringTag]`"
  - "Compare a custom tag to the built-in tags of `Array` and `Map`"
  - "Choose `toPrimitive` for coercion and `toStringTag` for labelling"
sources:
  - title: "MDN: Symbol.toPrimitive"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/toPrimitive
  - title: "MDN: Symbol.toStringTag"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/toStringTag
  - title: "MDN: Object.prototype.toString()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/toString
resources:
  - title: "MDN: Type coercion"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Type_coercion
    kind: docs
    note: "What the runtime is doing when it turns an object into a primitive for `+`, a template string, or a comparison. `Symbol.toPrimitive` is the hook that intercepts that conversion for your own objects."
  - title: "MDN: Symbol.toPrimitive — the hint parameter"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/toPrimitive#description
    kind: reference
    note: "The exact rules for which hint — `\"number\"`, `\"string\"` or `\"default\"` — each coercion context passes. The reference for the branch logic in the first example."
---

## One method for every coercion

When JavaScript needs a primitive out of your object — for arithmetic, for a template string, for a comparison — it calls the object's `[Symbol.toPrimitive]` method if it has one, passing a **hint** that says which kind of primitive the context wants: `"number"`, `"string"`, or `"default"`. One method, three contexts, and you decide each:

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

Three coercions of the same object, three different results. `+m` is arithmetic, so the hint is `"number"` and the method returns the raw `this.cents`, `1999`. `` `${m}` `` is a template string, so the hint is `"string"` and you get the formatted `$19.99`. `m + ""` is the ambiguous `+` operator, which could mean add or concatenate, so the hint is `"default"` and the method returns `Money(1999)`. Without `[Symbol.toPrimitive]`, all three would fall back to the default `toString`/`valueOf` dance and print something like `[object Object]`. This one method puts the object in full control of how it becomes a primitive.

```quiz
id: tpt-hint
question: "In `+money`, what hint does `[Symbol.toPrimitive]` receive?"
options:
  - text: "`\"number\"` — the unary `+` wants a number"
    correct: true
  - "`\"string\"`"
  - "`\"default\"`"
  - "No hint is passed"
explain: "The unary `+` operator is a numeric context, so it passes the hint `\"number\"`. A template string passes `\"string\"`; the binary `+` and `==` pass `\"default\"` because they are ambiguous between arithmetic and concatenation."
```

## Labelling with toStringTag

The other half of self-presentation is `Symbol.toStringTag`. It does not change coercion — it sets the word the runtime puts inside the `[object Tag]` string that `Object.prototype.toString` produces. By default a plain object is `[object Object]`; a getter under `Symbol.toStringTag` overrides the tag:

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

The custom class now reports `[object Temperature]`. The last two lines show this is the same mechanism the built-ins use: an array is `[object Array]` and a `Map` is `[object Map]` because `Array` and `Map` each define their own `[Symbol.toStringTag]`. This string is the most reliable way to identify a built-in type across realms (where `instanceof` can fail), which is why libraries sometimes test `Object.prototype.toString.call(x)` instead of `typeof`.

```quiz
id: tpt-tag
question: "What does `[Symbol.toStringTag]` control?"
options:
  - text: "The word inside the `[object Tag]` string returned by `Object.prototype.toString`"
    correct: true
  - "How the object is coerced to a number"
  - "Whether the object is iterable"
  - "The object's `console.log` output directly"
explain: "`Symbol.toStringTag` sets only the tag in `Object.prototype.toString.call(x)` — the `Tag` in `[object Tag]`. Coercion to a primitive is `Symbol.toPrimitive`'s job, and iteration is `Symbol.iterator`'s; it does not change `console.log` formatting, which uses its own inspection."
```

```mistakes
- **Confusing the two symbols.** `toPrimitive` governs coercion to number/string/default; `toStringTag` only sets the `[object Tag]` label. They solve different problems.
- **Forgetting the `default` hint.** `obj + x` and `obj == y` pass `"default"`, not `"number"` or `"string"`. Handle it, or those contexts fall through.
- **Making `toStringTag` a plain data property and expecting `console.log` to change.** `console.log(obj)` uses Node's inspector, not `Object.prototype.toString`. The tag shows up only through `toString.call`.
- **Returning an object from `toPrimitive`.** It must return a primitive. Returning an object throws a `TypeError` at coercion time.
```

## Practice

```task
id: tpt-duration
title: Coerce a duration two ways
goal: |
  Work in `~/lab/symbols-and-well-known-symbols/coerce`. Write `duration.ts` with a class `Duration` holding `seconds: number` (set with `this.seconds = seconds`). Give it `[Symbol.toPrimitive]` that returns `this.seconds` for the `"number"` hint and `` `${this.seconds}s` `` otherwise. Make `const d = new Duration(90)`, then print `+d` and `` `${d}` ``.

  The output must be exactly:

  ```
  90
  90s
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols/coerce
hints:
  - 'Set the field explicitly: `this.seconds = seconds`.'
  - 'Branch on `hint === "number"`; return the string form otherwise.'
  - '`+d` uses the number hint; a template string uses the string hint.'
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
  Still in `~/lab/symbols-and-well-known-symbols/coerce`, write `tagged.ts` with a class `Celsius` that has a `get [Symbol.toStringTag]()` returning `"Celsius"`. Print `Object.prototype.toString.call(new Celsius())`.

  The output must be exactly:

  ```
  [object Celsius]
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols/coerce
hints:
  - 'Use a getter: `get [Symbol.toStringTag]() { return "Celsius" }`.'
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
