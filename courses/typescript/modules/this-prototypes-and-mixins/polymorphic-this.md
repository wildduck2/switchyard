---
id: polymorphic-this
title: "Polymorphic this"
summary: "A method typed to return `this` returns the *calling* type, not the class where the method is written — so a base method that returns `this` keeps a subclass's extra methods available through a chain. This `this` return type is the engine of fluent, subclass-aware builder APIs: every call hands back the exact subtype, so chaining a base method and then a subclass method type-checks. This lesson builds a fluent base, extends it, chains across both levels, and shows the `TS2339` error you get the moment a method returns the fixed base type instead of `this`."
minutes: 25
objectives:
  - "Type a method's return as `this` for subclass-aware chaining"
  - "Chain base and subclass methods on one fluent expression"
  - "Explain why `this` return preserves the subtype where a fixed base type loses it"
  - "Read the `TS2339` error when a fixed return type drops subclass methods"
  - "Recognize the fluent-builder pattern this enables"
sources:
  - title: "TypeScript Handbook: this Types"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#this-types
  - title: "TypeScript Handbook: this-based type guards"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#this-based-type-guards
  - title: "MDN: Method chaining"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Method
resources:
  - title: "TypeScript Handbook: Classes"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#class-heritage
    kind: docs
    note: "Background on class heritage and how a subtype relates to its base — the relationship a `this` return type tracks so chained calls keep the subtype."
  - title: "MDN: Chaining"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Optional_chaining
    kind: reference
    note: "General reference on chaining expressions in JavaScript; the fluent pattern here returns the object itself each call so method calls can be strung together."
---

## this as a return type

A method can be typed to return `this` — a special type that means "the type of whatever object this method was called on." Written in a base class, it does *not* mean "the base type"; it means the exact subtype at the call site. That is precisely what a fluent API needs: each method returns the object so you can keep calling, and with `this` as the return type, the object keeps its full subtype the whole way down the chain. Here a base `Box` and a subclass `LabeledBox` both return `this`, and a single expression mixes their methods:

```console runnable
$ cd ~/lab/this-prototypes-and-mixins

$ cat > fluent.ts <<'EOF'
class Box {
  protected items: string[] = []
  add(item: string): this {
    this.items.push(item)
    return this
  }
  list() {
    return this.items.join(",")
  }
}

class LabeledBox extends Box {
  label = ""
  setLabel(l: string): this {
    this.label = l
    return this
  }
}

const b = new LabeledBox().add("a").setLabel("x").add("b")
console.log(b.label + ": " + b.list())
EOF

$ tsx fluent.ts
x: a,b
```

Follow the chain on `new LabeledBox()`. `.add("a")` is defined on `Box` and returns `this` — and because it was called on a `LabeledBox`, its return type is `LabeledBox`, not `Box`. So `.setLabel("x")`, which only `LabeledBox` has, is available next. `setLabel` also returns `this` (a `LabeledBox`), so `.add("b")` chains again. The runtime result is a box labelled `x` holding `a` and `b`, printing `x: a,b`. One `this` return type on the base method carried the subtype `LabeledBox` through every link.

```quiz
id: pt-this-return
question: "A base method `add()` is typed `add(): this`. Called on a subclass instance, what type does `add()` return?"
options:
  - text: "The subclass type — `this` resolves to the type of the object the method was called on"
    correct: true
  - "The base class type, always"
  - "`void`"
  - "A union of the base and every subclass"
explain: "`this` as a return type is polymorphic: it is the type of the receiver at the call site. Call `add()` on a subclass and it returns the subclass type, so subclass-only methods remain available in a chain."
```

## What goes wrong with a fixed return type

Swap the `this` return for the concrete base type and the chain breaks at compile time. If `add` is declared to return `Box`, then after `.add(...)` the compiler only knows it has a `Box` — it has forgotten the object is really a `LabeledBox` — so a following `.setLabel(...)` is rejected:

```console runnable
$ cat > fluent-bad.ts <<'EOF'
class Box {
  protected items: string[] = []
  add(item: string): Box {
    this.items.push(item)
    return this
  }
}

class LabeledBox extends Box {
  label = ""
  setLabel(l: string): this {
    this.label = l
    return this
  }
}

const b = new LabeledBox().add("a").setLabel("x")
EOF

$ tsc --noEmit fluent-bad.ts
fluent-bad.ts(17,37): error TS2339: Property 'setLabel' does not exist on type 'Box'.
```

`TS2339` is the whole argument for `this`. `add(): Box` throws away the subtype: at runtime the object is still a `LabeledBox` (returning `this` returns the real object), but the *type* after `.add("a")` is now `Box`, and `Box` has no `setLabel`, so the chain is rejected at column 37 — right where `.setLabel` is read. Returning `this` instead keeps the static type in step with the runtime object. When you write a fluent or builder API meant to be subclassed, every chainable method returns `this`, never the class name. The `this` type also powers `this`-based type guards (`asserts this is …`), which [[type-guards-and-assertions]] covers.

```quiz
id: pt-fixed-return
question: "Why does returning the concrete base type (`: Box`) from a chainable method break subclass chaining?"
options:
  - text: "After the call the static type is `Box`, which lacks subclass-only methods, even though the runtime object is the subclass"
    correct: true
  - "Returning `Box` creates a new base instance and loses the data"
  - "`instanceof` stops working"
  - "It does not break; `: Box` and `: this` behave identically"
explain: "Returning `this` is a value fact (the same object) and a type fact (the receiver's type). Hard-coding `: Box` keeps the value but narrows the type to `Box`, so subclass methods disappear from the chain and `TS2339` fires. The runtime object is unchanged."
```

```mistakes
- **Hard-coding the class name as the return type of a chainable method.** `: ClassName` freezes the type and breaks chaining for subclasses. Use `: this`.
- **Returning a new instance instead of `this`.** `return new Box(...)` would start a fresh object and lose accumulated state. Fluent methods mutate and `return this`.
- **Expecting `this` return types to help non-subclassed classes.** On a `final`-style class with no subclasses, `: this` and `: ClassName` behave the same; the payoff is only when the method is inherited.
- **Forgetting that `this` return is a type feature, not a runtime one.** The emitted JavaScript just `return this`. The `this` type changes only what the compiler tracks, so a wrong runtime `this` (a detached call) still misbehaves.
```

## Practice

```task
id: pt-fluent-query
title: A fluent builder that keeps its subtype
goal: |
  Work in `~/lab/this-prototypes-and-mixins`. Write `query.ts` with a base class `Query` that has a `protected parts: string[] = []`, a method `select(col: string): this` that pushes `"SELECT " + col` and returns `this`, and a `build()` returning `parts.join(" | ")`. Add a subclass `OrderedQuery` with `orderBy(col: string): this` that pushes `"ORDER BY " + col` and returns `this`. On a `new OrderedQuery()`, chain `.select("id").orderBy("name").select("age")`, then print `build()`.

  The output must be exactly:

  ```
  SELECT id | ORDER BY name | SELECT age
  ```
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - 'Both `select` and `orderBy` must be typed `: this` and `return this`.'
  - 'Because `select` returns `this`, calling it on an `OrderedQuery` keeps `orderBy` available.'
  - 'Run it with `tsx query.ts`.'
checks:
  - name: The cross-level chain builds in order
    run: cd /home/learner/lab/this-prototypes-and-mixins && tsx query.ts
    expect: |
      SELECT id | ORDER BY name | SELECT age
solution: |
  cd ~/lab/this-prototypes-and-mixins
  cat > query.ts <<'EOF'
  class Query {
    protected parts: string[] = []
    select(col: string): this {
      this.parts.push("SELECT " + col)
      return this
    }
    build() {
      return this.parts.join(" | ")
    }
  }

  class OrderedQuery extends Query {
    orderBy(col: string): this {
      this.parts.push("ORDER BY " + col)
      return this
    }
  }

  const q = new OrderedQuery().select("id").orderBy("name").select("age")
  console.log(q.build())
  EOF
  tsx query.ts
```

```task
id: pt-fixed-breaks
title: Prove a fixed return type breaks the chain
goal: |
  Still in `~/lab/this-prototypes-and-mixins`, write `broken-chain.ts` with a base class `Stack` whose `push(n: number): Stack` (note: returns `Stack`, not `this`) does `this.items.push(n); return this` over a `protected items: number[] = []`, and a subclass `NamedStack` adding `rename(s: string): this`. Chain `new NamedStack().push(1).rename("x")` so the compiler rejects the `.rename` call.

  Confirm the compiler catches it: `tsc --noEmit broken-chain.ts` must report a `TS2339` error.
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - 'Declare `push(n: number): Stack` with the concrete base type, not `this`.'
  - 'After `.push(1)` the type is `Stack`, which has no `rename`.'
  - 'Grep the compiler output for `TS2339`.'
checks:
  - name: The subclass method after a fixed-return call is a TS2339 error
    run: cd /home/learner/lab/this-prototypes-and-mixins && tsc --noEmit broken-chain.ts 2>&1 | grep -q 'TS2339' && echo caught
    expect: caught
solution: |
  cd ~/lab/this-prototypes-and-mixins
  cat > broken-chain.ts <<'EOF'
  class Stack {
    protected items: number[] = []
    push(n: number): Stack {
      this.items.push(n)
      return this
    }
  }

  class NamedStack extends Stack {
    name = ""
    rename(s: string): this {
      this.name = s
      return this
    }
  }

  const s = new NamedStack().push(1).rename("x")
  EOF
  tsc --noEmit broken-chain.ts 2>&1 | grep 'TS2339'
```
