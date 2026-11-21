---
id: polymorphic-this
title: "Polymorphic this"
summary: "A method typed to return `this` returns the type of the object it was called on, not the class where the method is written. So a base method that returns `this` keeps the extra methods of a subclass available through a chain. This return type is what makes fluent builder APIs work with subclasses, because every call returns the exact subtype, so a chain of a base method and then a subclass method type-checks. This lesson builds a fluent base class, extends it and chains across both levels. Then it shows the `TS2339` error you get when a method returns the fixed base type instead of `this`."
minutes: 25
objectives:
  - "Type a method's return as `this` for subclass-aware chaining"
  - "Chain base and subclass methods on one fluent expression"
  - "Explain why a `this` return type keeps the subtype where a fixed base type loses it"
  - "Read the `TS2339` error when a fixed return type drops subclass methods"
  - "Recognize the fluent-builder pattern this enables"
sources:
  - title: "TypeScript Handbook: Classes (this Types)"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#this-types
  - title: "TypeScript Handbook: Classes (this-Based Type Guards)"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#this-based-type-guards
  - title: "MDN Glossary: Method"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Method
resources:
  - title: "TypeScript Handbook: Classes (Class Heritage)"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#class-heritage
    kind: docs
    note: "The section on `implements` and `extends` clauses, which shows how a derived class relates to its base. A `this` return type follows that relationship, so chained calls keep the derived type."
  - title: "TypeScript Handbook: Advanced Types (Polymorphic this Types)"
    url: https://www.typescriptlang.org/docs/handbook/advanced-types.html#polymorphic-this-types
    kind: docs
    note: "The section builds a `BasicCalculator` whose methods return `this`, then extends it into a `ScientificCalculator` whose chains mix the old and new methods. It is the same fluent pattern as this lesson, and it names the problem that a fixed return type causes."
---

## `this` as a return type

A method can be typed to return `this`, a special type that means the type of whatever object the method was called on. Written in a base class, it does not mean the base type. It means the exact subtype at the call site. That is what a fluent API needs. Each method returns the object so that you can keep calling, and with `this` as the return type, the object keeps its full subtype all the way down the chain. Here a base class `Box` and a subclass `LabeledBox` both return `this`, and a single expression mixes their methods:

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

Follow the chain on `new LabeledBox()`. `.add("a")` is defined on `Box` and returns `this`, and because it was called on a `LabeledBox`, its return type is `LabeledBox`, not `Box`. So `.setLabel("x")`, which only `LabeledBox` has, is available next. `setLabel` also returns `this`, which is a `LabeledBox`, so `.add("b")` chains again. At runtime the result is a box labeled `x` that holds `a` and `b`, so the program prints `x: a,b`. One `this` return type on the base method carried the subtype `LabeledBox` through every link.

```quiz
id: pt-this-return
question: "A base method `add()` is typed `add(): this`. Called on a subclass instance, what type does `add()` return?"
options:
  - text: "The subclass type, because `this` resolves to the type of the object the method was called on"
    correct: true
  - "The base class type, because the method is declared in the base class"
  - "`void`, because a method that returns `this` returns nothing new"
  - "A union of the base and every subclass, because `this` could be any of them"
explain: "`this` as a return type is polymorphic. It is the type of the object that receives the call. Call `add()` on a subclass, and it returns the subclass type, so methods that only the subclass has stay available in a chain."
```

## What goes wrong with a fixed return type

Replace the `this` return type with the concrete base type, and the chain breaks at compile time. If `add` is declared to return `Box`, then after `.add(...)` the compiler knows only that it has a `Box`. It has forgotten that the object is still a `LabeledBox`, so the `.setLabel(...)` that follows is rejected:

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

This `TS2339` is the reason to return `this`. `add(): Box` throws away the subtype. At runtime the object is still a `LabeledBox`, because `return this` returns the real object, but the type after `.add("a")` is now `Box`. `Box` has no `setLabel`, so the position `(17,37)` points at `setLabel` on line 17. Returning `this` keeps the static type in step with the runtime object. When you write a fluent or builder API that is meant to be subclassed, every chainable method returns `this`, never the class name. The `this` type also allows `this`-based type guards, methods that return `this is Type`, and [[type-guards-and-assertions]] covers type guards.

```quiz
id: pt-fixed-return
question: "Why does returning the concrete base type (`: Box`) from a chainable method break subclass chaining?"
options:
  - text: "The subclass methods disappear from the chain, because after the call the static type is `Box`, even though the runtime object is the subclass"
    correct: true
  - "The data is lost, because returning `Box` creates a new base instance"
  - "`instanceof` stops working, because the object is now a `Box`"
  - "Nothing breaks, because `: Box` and `: this` behave the same"
explain: "`return this` returns the same object, and the `this` type says that its type is the type of the object that received the call. Writing `: Box` keeps the same object but widens the type to `Box`, so subclass methods disappear from the chain and `TS2339` appears. The runtime object is unchanged."
```

```mistakes
- **Writing the class name as the return type of a chainable method.** `: ClassName` fixes the type and breaks chaining for subclasses. Use `: this`.
- **Returning a new instance instead of `this`.** `return new Box(...)` would start a new object and lose the state built up so far. Fluent methods change the object and `return this`.
- **Expecting a `this` return type to help a class that nothing extends.** On a class with no subclasses, `: this` and `: ClassName` behave the same. The difference shows only when a subclass inherits the method.
- **Forgetting that a `this` return type is a type feature, not a runtime one.** The emitted JavaScript only has `return this`. The `this` type changes only what the compiler tracks, so a wrong `this` at runtime, such as in a detached call, still misbehaves.
```

## Practice

```task
id: pt-fluent-query
title: A fluent builder that keeps its subtype
goal: |
  Work in `~/lab/this-prototypes-and-mixins`. Write `query.ts` with three parts:

  - A base class `Query` with a field `protected parts: string[] = []`, a method `select(col: string): this` that pushes `"SELECT " + col` and returns `this`, and a method `build()` that returns `this.parts.join(" | ")`.
  - A subclass `OrderedQuery` with a method `orderBy(col: string): this` that pushes `"ORDER BY " + col` and returns `this`.
  - The chain `new OrderedQuery().select("id").orderBy("name").select("age")`, and a `console.log` that prints its `build()`.

  The output of `tsx query.ts` must be exactly:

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
  - name: The chain across both classes builds in order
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
  Work in `~/lab/this-prototypes-and-mixins`. Write `broken-chain.ts` with three parts:

  - A base class `Stack` with a field `protected items: number[] = []` and a method `push(n: number): Stack` that pushes `n` and returns `this`. Its return type is `Stack`, not `this`.
  - A subclass `NamedStack` that adds a method `rename(s: string): this`.
  - The chain `new NamedStack().push(1).rename("x")`, which the compiler rejects at `.rename`.

  The check runs `tsc --noEmit broken-chain.ts`, and its output must contain `TS2339`.
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - 'Declare `push(n: number): Stack` with the concrete base type, not `this`.'
  - 'After `.push(1)` the type is `Stack`, which has no `rename`.'
  - 'The check searches the `tsc` output for `TS2339`.'
checks:
  - name: The subclass method after a fixed return type is a TS2339 error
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
